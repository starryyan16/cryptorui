# 在 Mac 上连接 IBKR 行情

1. 登录 Trader Workstation（TWS）或 IB Gateway。打开「全局配置 → API → 设置」，启用套接字客户端，保留「只读 API」和仅允许本机连接。记下套接字端口。[IBKR 连接说明](https://www.interactivebrokers.com/campus/trading-lessons/installing-configuring-tws-for-the-api/)
2. 下载并安装与你的 Mac 架构匹配的 TWS API SDK。在安装目录下的 `source/pythonclient` 运行以下命令。用 SDK 支持的 Python 版本创建虚拟环境，cryptorui 会自动查找这个位置。[IBKR 官方 SDK 下载](https://download2.interactivebrokers.com/installers/tws-api/index.html)[IBKR Python API 安装说明](https://www.interactivebrokers.com/docs/tws-api/doc/install-the-tws-api-on-mac-os-linux)

   ```sh
   python3 -m venv "$HOME/Library/Application Support/cryptorui/IBKR"
   "$HOME/Library/Application Support/cryptorui/IBKR/bin/python3" -m pip install .
   ```

3. 打开 cryptorui 的市场选择器，选「美股 → 连接设置」，填入端口并点击「保存并连接」。默认端口为 TWS 模拟盘 7497、实盘 7496，IB Gateway 模拟盘 4002、实盘 4001。搜索代码或英文名称，例如 AAPL、Apple、NVDA、SPY。

报价和日 K 均使用 IBKR 数据。权限不足时，IBKR 可能提供延迟报价，图表仍可能需要实时行情订阅。价格提醒使用带有近时成交时间的实时报价。[IBKR 行情类型](https://interactivebrokers.github.io/tws-api/market_data_type.html)
