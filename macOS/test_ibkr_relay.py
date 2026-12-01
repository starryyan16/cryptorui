from http.client import HTTPSConnection
from pathlib import Path
import ssl
from tempfile import TemporaryDirectory
from threading import Thread
import unittest

from ibkr_relay import MarketRelay, identity, market_request


class RelayTests(unittest.TestCase):
    def test_only_documented_market_requests_are_accepted(self):
        self.assertEqual(("search", "BRK B"), market_request("/market/search?value=BRK+B"))
        self.assertEqual(("candles", "265598"), market_request("/market/candles?value=265598"))
        self.assertIsNone(market_request("/market/quote?value=AAPL"))
        self.assertIsNone(market_request("/market/search?value=a&value=b"))
        self.assertIsNone(market_request("/market/order?value=265598"))
        self.assertIsNone(market_request("https://example.com/market/quote?value=265598"))

    def test_public_quote_requires_token_over_tls(self):
        calls = []

        def quote(*args):
            calls.append(args)
            return b'{"data":{"last":12.34}}'

        with TemporaryDirectory() as folder:
            cert_dir = Path(folder)
            context, pin = identity(cert_dir, "localhost")
            self.assertEqual(64, len(pin))
            client_tls = ssl.create_default_context(cafile=str(cert_dir / "cert.pem"))
            with MarketRelay(("127.0.0.1", 0), context, 7496, "a" * 64, query=quote) as server:
                worker = Thread(target=server.serve_forever)
                worker.start()
                try:
                    port = server.server_address[1]
                    client = HTTPSConnection("localhost", port, context=client_tls, timeout=5)
                    client.request("GET", "/market/quote?value=265598")
                    response = client.getresponse()
                    self.assertEqual(401, response.status)
                    response.read()
                    client.close()
                    self.assertEqual([], calls)
                    client = HTTPSConnection("localhost", port, context=client_tls, timeout=5)
                    client.request("GET", "/market/quote?value=265598", headers={"Authorization": "Bearer " + "a" * 64})
                    response = client.getresponse()
                    self.assertEqual(200, response.status)
                    self.assertEqual(b'{"data":{"last":12.34}}', response.read())
                    client.close()
                    self.assertEqual([("quote", "265598")], calls)
                finally:
                    server.shutdown()
                    worker.join()


if __name__ == "__main__":
    unittest.main()
