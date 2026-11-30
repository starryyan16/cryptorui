# iPhone 后台合约报价

在持续联网的 Mac 或服务器上运行此程序。它每 60 秒读取 Binance U 本位 BTCUSDT 永续合约的最新一笔成交，向 Apple 推送一次价格和成交时间。设备实际收到更新的时间由 iOS 决定。每条报价在成交后 90 秒过期。[Binance 合约成交接口](https://developers.binance.com/docs/derivatives/usds-margined-futures/market-data/rest-api/Recent-Trades-List) · [Apple 广播推送](https://developer.apple.com/documentation/usernotifications/sending-broadcast-push-notification-requests-to-apns)

这个广播频道只用于 BTCUSDT U 本位永续。切换交易对时，iPhone 会让系统择机更新新交易对的报价。

## 配置频道

1. 使用有推送权限的 Apple Developer Program 团队，在开发者后台打开 **Certificates, Identifiers & Profiles → Identifiers**。选择 iPhone 主 App 的 Bundle ID，在 **Push Notifications** 下启用 **Broadcast Capability** 并保存。[Apple 配置说明](https://developer.apple.com/documentation/usernotifications/setting-up-broadcast-push-notifications)
2. 在 Apple Push Notifications Console 中选择同一个 App 和环境，在 **Channels** 创建 Live Activity 频道，存储策略选择 **No Message Storage**。复制完整的 Channel ID。Xcode 开发签名使用 Sandbox，TestFlight 和 App Store 使用 Production。[推送控制台](https://icloud.developer.apple.com/dashboard)
3. 在 Xcode 的 iPhone 主 App target 的 **Signing & Capabilities** 添加 **Push Notifications** 并确认签名描述文件包含推送权限。在本地文件 `iOS/Local.xcconfig` 设置 `PRICE_ISLAND_CHANNEL = 复制的频道ID`。如果 ID 含连续的两个斜杠，用 `/$()/` 代替 `//` 以避免 xcconfig 将后半段视为注释。该值写入 App 的 `PriceIslandBroadcastChannel`。重新构建、安装，并在 App 中开启一次新的实时活动。
4. 在开发者后台的 **Keys** 中创建或选择允许向该 App 和环境推送的 APNs 密钥。把下载的 `.p8` 文件留在运行推送程序的机器上。记录 Key ID、Team ID 和主 App 的 Bundle ID。

## 启动推送

在仓库根目录用 Node.js 22 或更新版本运行，替换以下示例值。使用开发签名时选择 `sandbox`，发布签名选择 `production`。

```sh
export APNS_ENV=sandbox
export APNS_BUNDLE_ID='你的主App的BundleID'
export APNS_TEAM_ID='你的TeamID'
export APNS_KEY_ID='你的KeyID'
export APNS_KEY_FILE='/本机密钥目录/AuthKey_XXXXXXXXXX.p8'
export APNS_CHANNEL_ID='同一环境的完整频道ID'
node iOS/Push/relay.mjs
```

保持进程运行，按 Control-C 结束。程序使用公开合约行情，不需要 Binance 账号。若 Apple 返回权限或频道配置错误，终端会显示原因并退出。网络临时故障和限流会触发退避重试。

可在仓库根目录运行 `node --test iOS/Push/relay.test.mjs`，检查报价有效期、推送签名和本地 HTTP/2 请求。
