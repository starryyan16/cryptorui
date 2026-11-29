import { createPrivateKey, sign } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { connect } from 'node:http2'
import { setTimeout as sleep } from 'node:timers/promises'
import { pathToFileURL } from 'node:url'

export const tradesURL = 'https://fapi.binance.com/fapi/v1/trades?symbol=BTCUSDT&limit=1'
const interval = 60_000
const staleAfter = 90_000

export function activityUpdate(trade, now = Date.now()) {
  if (typeof trade?.price !== 'string' || !/^\d+(?:\.\d+)?$/.test(trade.price) ||
      !Number.isFinite(Number(trade.price)) || Number(trade.price) <= 0 ||
      !Number.isSafeInteger(trade.time) || trade.time <= 0) {
    throw new Error('Binance 返回了无效的成交记录')
  }
  if (trade.time + staleAfter <= now || trade.time > now + 5_000) {
    throw new Error('成交时间超出有效范围，请检查行情和系统时钟')
  }
  return {
    aps: {
      event: 'update',
      timestamp: Math.floor(now / 1_000),
      'stale-date': Math.floor((trade.time + staleAfter) / 1_000),
      'content-state': { price: trade.price, tradeTime: trade.time },
    },
  }
}

export function tokenProvider(teamID, keyID, key) {
  const encode = obj => Buffer.from(JSON.stringify(obj)).toString('base64url')
  let token, issued
  return (now = Math.floor(Date.now() / 1_000)) => {
    if (token && now >= issued && now - issued < 40 * 60) return token
    const content = encode({ alg: 'ES256', kid: keyID }) + '.' + encode({ iss: teamID, iat: now })
    const signature = sign('sha256', Buffer.from(content), { key, dsaEncoding: 'ieee-p1363' })
    token = content + '.' + signature.toString('base64url')
    issued = now
    return token
  }
}

function httpError(source, status, reason, retryAfter) {
  const error = new Error([source, status, reason].filter(Boolean).join(' '))
  error.permanent = status >= 400 && status < 500 && ![408, 418, 429].includes(status)
  const seconds = Number(retryAfter)
  if (Number.isFinite(seconds) && seconds > 0) error.delay = seconds * 1_000
  return error
}

export async function latestTrade() {
  const response = await fetch(tradesURL, { signal: AbortSignal.timeout(12_000), cache: 'no-store' })
  if (!response.ok) {
    throw httpError('Binance', response.status, response.statusText, response.headers.get('retry-after'))
  }
  const trades = await response.json()
  return trades[0]
}

export function broadcast(session, { bundleID, channel, token }, payload) {
  return new Promise((resolve, reject) => {
    const request = session.request({
      ':method': 'POST',
      ':path': '/4/broadcasts/apps/' + bundleID,
      authorization: 'bearer ' + token(),
      'apns-channel-id': channel,
      'apns-push-type': 'liveactivity',
      'apns-expiration': '0',
      'apns-priority': '5',
      'content-type': 'application/json',
    })
    const timer = setTimeout(() => request.destroy(new Error('APNs 请求超时')), 15_000)
    let headers, body = ''
    request.setEncoding('utf8')
    request.on('response', value => { headers = value })
    request.on('data', chunk => { body += chunk })
    request.on('error', reject)
    request.on('end', () => {
      if (headers?.[':status'] === 200) return resolve()
      reject(httpError('APNs', headers?.[':status'], body, headers?.['retry-after']))
    })
    request.on('close', () => {
      clearTimeout(timer)
      reject(new Error('APNs 连接关闭'))
    })
    request.end(JSON.stringify(payload))
  })
}

async function run() {
  const required = name => {
    if (!process.env[name]?.trim()) throw new Error('缺少环境变量 ' + name)
    return process.env[name].trim()
  }
  const environment = required('APNS_ENV')
  if (!['sandbox', 'production'].includes(environment)) throw new Error('APNS_ENV 应为 sandbox 或 production')
  const endpoint = environment === 'sandbox' ? 'https://api.sandbox.push.apple.com' : 'https://api.push.apple.com'
  const key = createPrivateKey(readFileSync(required('APNS_KEY_FILE')))
  const settings = {
    bundleID: required('APNS_BUNDLE_ID'),
    channel: required('APNS_CHANNEL_ID'),
    token: tokenProvider(required('APNS_TEAM_ID'), required('APNS_KEY_ID'), key),
  }

  let session, lastTime = 0, backoff = interval
  try {
    for (;;) {
      let delay = interval
      try {
        const trade = await latestTrade()
        const payload = activityUpdate(trade)
        if (trade.time > lastTime) {
          if (!session || session.closed || session.destroyed) {
            session = connect(endpoint)
            session.on('error', error => console.error('APNs:', error.message))
          }
          await broadcast(session, settings, payload)
          lastTime = trade.time
        }
        backoff = interval
      } catch (error) {
        if (error.permanent) throw error
        console.error(error.message)
        session?.destroy()
        delay = Math.max(backoff, error.delay || 0)
        backoff = Math.min(backoff * 2, 15 * interval)
      }
      await sleep(delay)
    }
  } finally {
    session?.destroy()
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  run().catch(error => {
    console.error(error.message)
    process.exitCode = 1
  })
}
