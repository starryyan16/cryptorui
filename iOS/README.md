# 在 iPhone 和 iPad 上使用 cryptorui灵动岛

打开 App，点当前交易对可搜索 Binance 的三个市场、同花顺 A 股和 IBKR 美股。首次默认选择 BTCUSDT U 本位永续。点「开启」后可以查看报价，在图表中切换 1min、15min 和 1h 周期。iPad 支持横屏和竖屏，实时活动显示在锁屏。支持灵动岛的 iPhone 也可以在灵动岛查看报价。最低系统版本为 iOS 18 或 iPadOS 18。

## 安装 iOS SDK

iOS SDK 随完整版 Xcode 提供。macOS 15.5 可以安装 Xcode 16.4，内含 iOS 18.5 SDK。从 Apple 下载后，将 Xcode.app 放入「应用程序」，打开一次完成组件安装。若 iPhone 系统或本机 macOS 已更新，可按 Apple 的支持表选择版本。[下载 Xcode](https://developer.apple.com/download/all/?q=Xcode%2016.4) · [兼容版本](https://developer.apple.com/xcode/system-requirements/)

在 Xcode → Settings → Locations 中，把 **Command Line Tools** 设为刚安装的 Xcode。在终端运行下面两条命令。第一条应列出 iOS，第二条会打印真机 SDK 的完整路径。

```sh
xcodebuild -showsdks
xcrun --sdk iphoneos --show-sdk-path
```

## 签名并安装到自己的 iPhone 或 iPad

1. 在 Xcode → Settings → Accounts 登录 Apple 账户，选中开发团队。打开 **Manage Certificates**，已有 **Apple Development** 证书即可使用，也可以点「+」创建。运行 `security find-identity -v -p codesigning` 可查看钥匙串中带私钥的有效签名身份。使用自己的 iPhone 测试本地实时活动，可以选择 Personal Team。[Apple 证书说明](https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates) · [个人团队说明](https://developer.apple.com/help/account/basics/about-your-developer-account)
2. 打开同目录的 **PriceIsland.xcodeproj**。在两个 targets（PriceIslandPhone 和 PriceIslandWidget）的 **Signing & Capabilities** 中勾选 **Automatically manage signing**，并选择同一个 Team。若默认 Bundle ID 已被占用，在本目录创建 `Local.xcconfig`，写入 `PRICE_ISLAND_APP_ID = com.yourname.btcisland`，将示例换成自己的唯一标识；扩展会自动追加 `.widget`。
3. 将 iPhone 或 iPad 连接到 Mac，按设备提示完成配对，并在设备的「设置 → 隐私与安全性」启用开发者模式。选择 **PriceIslandPhone** scheme 和对应设备，点击运行。只想先看界面时，可选择带灵动岛的 iPhone 模拟器，模拟器运行无需开发签名。[Apple 真机运行指南](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

## A 股和美股

- **A 股**选择「A 股」，将自己的同花顺 API Key 粘贴到应用内并保存。密钥保存到本机钥匙串，供应用向同花顺请求行情和日 K。
- **美股**在同一网络的 Mac 保持 TWS 登录。在 Mac 版选择「美股 → 连接设置 → 开启行情共享」，点击「复制共享码」。在 iPad 或 iPhone 的「美股 → 连接设置」粘贴共享码，允许本地网络访问。Mac 通过 TLS 共享证券搜索、报价和日 K。iPad 会验证 Mac 的证书并保存共享码到钥匙串。每次重新开启共享需要使用新的共享码。日 K 和实时报价取决于 IBKR 行情权限。[IBKR 权限和配置](../macOS/IBKR.md)

## 价格提醒响铃

iOS 26 或 iPadOS 26 及以上可在「价格提醒」开启「到价后 5 秒响铃」。在系统提示里允许闹钟权限，也可用「测试响铃」检查。后台检查价格的时机仍由系统决定。

## 暂停或关闭行情

点「暂停显示」会保留最后一次报价，同时停止订阅和后台刷新。点「恢复显示」会重新接收行情。点「关闭」会从灵动岛及锁屏移除这个 App 的实时活动，取消后台刷新和自动重连。下次需要报价时，再点「开启」。

## 前台与后台更新

界面显示 Binance 提供的原始成交时间。App 会用同一次 HTTPS 响应中的服务器时间校准报价的有效期，手机与交易所的时钟有几秒偏差时也能正确显示最新成交。

App 打开时通过 WebSocket 接收成交，默认模式下每约 2 秒把最新值更新到已开启的实时活动。使用免费个人团队时，切到后台后由 iOS 的「后台 App 刷新」择机唤醒 App。每次获准运行时，App 从 Binance 获取最近一笔合约成交并更新灵动岛及锁屏。请在 iPhone「设置 → 通用 → 后台 App 刷新」中允许本 App 刷新。系统决定运行时机，可能间隔较久；报价过期会显示「待更新」。点「关闭」会取消后续刷新。具备推送权限的开发团队还可配置 APNs 广播频道和一台持续运行的推送主机。推送程序按约 60 秒采样，过期时间按成交时间计算，实际送达频率由 iOS 决定。[后台推送配置](Push/README.md)

在项目根目录可运行以下命令，验证手机端报价状态、广播消息和现有行情实现。

```sh
swiftc -swift-version 6 Sources/PriceIsland/BinanceMarket.swift iOS/Shared/PerpetualQuote.swift iOS/Tests/QuoteStateChecks.swift -o /tmp/price-island-quote-check
/tmp/price-island-quote-check
node --test iOS/Push/relay.test.mjs
PRICE_ISLAND_LIVE_TEST=1 swift test
```
