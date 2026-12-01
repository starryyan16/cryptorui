import unittest
from types import SimpleNamespace

from ibkr_market import client_for


class Client:
    def __init__(self, wrapper):
        pass


class Wrapper:
    pass


class MarketAdapterTests(unittest.TestCase):
    def client(self, operation):
        return client_for(operation, (Client, object, Wrapper))

    def test_search_filters_to_us_dollar_listings(self):
        def sample(**change):
            fields = dict(secType="STK", currency="USD", primaryExchange="NASDAQ",
                          conId=265598, symbol="AAPL", description="Apple")
            return SimpleNamespace(contract=SimpleNamespace(**{**fields, **change}))

        client = self.client("search")
        client.symbolSamples(1, [sample(), sample(currency="CAD", primaryExchange="TSE"),
                                 sample(secType="OPT"), sample(primaryExchange="VALUE"),
                                 sample(symbol="SPY", primaryExchange="ARCA")])
        self.assertEqual(["AAPL", "SPY"], [row["symbol"] for row in client.value])
        self.assertTrue(client.done.is_set())

    def test_delayed_ticks_keep_last_trade_and_timestamp(self):
        client = self.client("quote")
        client.tickPrice(1, 68, 351.93, None)
        client.tickPrice(1, 68, -1, None)
        client.tickPrice(1, 75, 354, None)
        client.tickString(1, 88, "1796127585")
        client.marketDataType(1, 3)
        self.assertEqual(dict(last=351.93, close=354, time=1796127585, status="delayed"), client.quote)

    def test_permission_error_handles_both_sdk_signatures(self):
        for details in [(354, "Not subscribed"), (1796127585, 354, "Not subscribed", "")]:
            client = self.client("quote")
            client.error(1, *details)
            self.assertEqual("permission", client.failure)
            self.assertTrue(client.done.is_set())

    def test_historical_subscription_error_uses_the_code_in_any_language(self):
        client = self.client("candles")
        client.error(1, 1796130803049, 2188, "要获取实时历史数据，需要额外订阅该API。", "")
        self.assertEqual("permission", client.failure)
        self.assertTrue(client.done.is_set())

    def test_historical_data_waits_for_completion(self):
        client = self.client("candles")
        client.historicalData(1, SimpleNamespace(date="20261127", open=358.21, high=359.5,
                                                 low=355.64, close=358.54))
        self.assertFalse(client.done.is_set())
        client.historicalDataEnd(1, "", "")
        self.assertEqual(358.54, client.value[0]["close"])
        self.assertTrue(client.done.is_set())


if __name__ == "__main__":
    unittest.main()
