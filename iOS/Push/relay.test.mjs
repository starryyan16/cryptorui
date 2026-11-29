import test from 'node:test'
import assert from 'node:assert/strict'
import { generateKeyPairSync, verify } from 'node:crypto'
import { once } from 'node:events'
import { connect, createServer } from 'node:http2'
import { activityUpdate, broadcast, tokenProvider, tradesURL } from './relay.mjs'

const now = 1_790_000_000_000
const sample = { price: '59900.50', time: now - 10_000 }

test('publishes USDⓈ-M perpetual trade price with freshness based on the trade time', () => {
  assert.equal(tradesURL, 'https://fapi.binance.com/fapi/v1/trades?symbol=BTCUSDT&limit=1')
  assert.deepEqual(activityUpdate(sample, now), {
    aps: { event: 'update', timestamp: now / 1_000, 'stale-date': now / 1_000 + 80,
      'content-state': { price: '59900.50', tradeTime: sample.time } },
  })
  for (const trade of [undefined, { ...sample, price: 'NaN' }, { ...sample, price: '0' },
    { ...sample, time: now - 90_000 }, { ...sample, time: now + 6_000 }]) {
    assert.throws(() => activityUpdate(trade, now))
  }
})

test('ES256 provider token signs with the APNs key and rotates after 40 minutes', () => {
  const { publicKey, privateKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' })
  const token = tokenProvider('TEAM', 'KEY', privateKey)
  const [header, claims, signature] = token(now / 1_000).split('.')
  assert.deepEqual(JSON.parse(Buffer.from(header, 'base64url')), { alg: 'ES256', kid: 'KEY' })
  assert.deepEqual(JSON.parse(Buffer.from(claims, 'base64url')), { iss: 'TEAM', iat: now / 1_000 })
  assert.ok(verify('sha256', Buffer.from(header + '.' + claims),
    { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(signature, 'base64url')))
  assert.equal(token(now / 1_000), token(now / 1_000 + 1_800))
  assert.notEqual(token(now / 1_000), token(now / 1_000 + 2_400))
})

test('HTTP/2 broadcast uses channel headers and distinguishes throttling from invalid configuration', async () => {
  const server = createServer()
  const received = []
  const statuses = [200, 429, 403]
  server.on('stream', (stream, headers) => {
    let text = ''
    stream.on('data', chunk => { text += chunk })
    stream.on('end', () => {
      received.push({ headers, payload: JSON.parse(text) })
      stream.respond({ ':status': statuses.shift(), 'retry-after': '180' })
      stream.end()
    })
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  const client = connect('http://127.0.0.1:' + server.address().port)
  try {
    const settings = { bundleID: 'com.example.price', channel: 'Y2hhbm5lbA==', token: () => 'test-token' }
    const payload = activityUpdate(sample, now)
    await broadcast(client, settings, payload)
    assert.deepEqual(received[0].payload, payload)
    for (const [name, value] of Object.entries({
      ':method': 'POST', ':path': '/4/broadcasts/apps/com.example.price',
      'apns-channel-id': settings.channel, 'apns-expiration': '0', 'apns-priority': '5',
      'apns-push-type': 'liveactivity', authorization: 'bearer test-token',
    })) assert.equal(received[0].headers[name], value)
    await assert.rejects(broadcast(client, settings, payload), { permanent: false, delay: 180_000 })
    await assert.rejects(broadcast(client, settings, payload), { permanent: true })
  } finally {
    client.destroy()
    server.close()
  }
})
