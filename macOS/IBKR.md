# 在 Mac 上连接 IBKR 行情

1. 登录 Trader Workstation（TWS）或 IB Gateway。打开「全局配置 → API → 设置」，启用套接字客户端，保留「只读 API」和仅允许本机连接。记下套接字端口。[IBKR 连接说明](https://www.interactivebrokers.com/campus/trading-lessons/installing-configuring-tws-for-the-api/)
2. 下载并安装与你的 Mac 架构匹配的 TWS API SDK。在安装目录下的 `source/pythonclient` 运行以下命令。用 SDK 支持的 Python 版本创建虚拟环境，cryptorui 会自动查找这个位置。[IBKR 官方 SDK 下载](https://download2.interactivebrokers.com/installers/tws-api/index.html)[IBKR Python API 安装说明](https://www.interactivebrokers.com/docs/tws-api/doc/install-the-tws-api-on-mac-os-linux)

   ```sh
   python3 -m venv "$HOME/Library/Application Support/cryptorui/IBKR"
   "$HOME/Library/Application Support/cryptorui/IBKR/bin/python3" -m pip install .
   ```

3. 打开 cryptorui 的市场选择器，选「美股 → 连接设置」，填入端口并点击「保存并连接」。默认端口为 TWS 模拟盘 7497、实盘 7496，IB Gateway 模拟盘 4002、实盘 4001。搜索代码或英文名称，例如 AAPL、Apple、NVDA、SPY。

## 实时报价和日 K 的权限

1. 登录 IBKR 客户门户，打开「设置 → 交易平台 → 市场数据订阅」，确认 **Market Data API Acknowledgement（市场数据 API 声明）**。[IBKR 确认步骤](https://www.interactivebrokers.com/support/faq/content/market-data-api-acknowledgement-794571755)
2. 订阅覆盖目标证券、允许通过 TWS API 使用的 **美股 Level 1（L1）行情**。IBKR 的 L1 行情包含历史 K 线。开通前可在客户门户核对订阅的 API 覆盖和实际月费。IBKR 对个人账户通常要求账户净值至少为 500 美元或等值资金。[IBKR 行情要求](https://www.interactivebrokers.com/docs/market-data/requirements)

IBKR 官网列出的非专业用户月费如下。以客户门户显示的价格和资格为准。[IBKR 官方费率](https://www.interactivebrokers.com/en/pricing/market-data-pricing.php)

| 行情选择 | 参考月费 |
| --- | --- |
| NASDAQ (Network C/UTP) (L1)，覆盖 AAPL 等纳斯达克股票 | 1.50 美元。开通前向 IBKR 确认该单项在当前账户上是否覆盖 TWS API 日 K。 |
| US Equity and Options Add-On Streaming Bundle，官网明确支持实时 API | 4.50 美元。需另有 US Securities Snapshot and Futures Value Bundle，基础月费 10 美元，达到佣金条件可减免。 |

权限不足时，IBKR 仍可能提供延迟报价。连接成功后，cryptorui 大约每 15 秒重新请求报价。价格提醒使用带有近期成交时间的实时报价。[IBKR 美股 API 说明](https://www.interactivebrokers.com/support/faq/content/get-real-time-data-us-1491290694)
