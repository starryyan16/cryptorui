"""Read-only market data bridge for the official Interactive Brokers TWS Python API."""

import json
import math
import secrets
import signal
import sys
import threading
import time


def load_api():
    from ibapi.client import EClient
    from ibapi.contract import Contract
    from ibapi.wrapper import EWrapper
    return EClient, Contract, EWrapper


# TWS contract samples identify the primary exchange, rather than a country.
US_LISTINGS = {
    "AMEX", "ARCA", "BATS", "CBOE", "IEX", "LTSE", "MEMX", "NASDAQ",
    "NASDAQ.NCM", "NASDAQ.NGM", "NASDAQ.NMS", "NYSE", "NYSEAMERICAN",
    "NYSEARCA", "OTCBB", "PEARL", "PINK",
}
PRICE_TICKS = {4: "last", 6: "high", 7: "low", 9: "close", 14: "open",
               68: "last", 72: "high", 73: "low", 75: "close", 76: "open"}
STATES = {1: "live", 2: "frozen", 3: "delayed", 4: "delayedFrozen"}


def client_for(operation, api):
    EClient, _, EWrapper = api

    class Client(EWrapper, EClient):
        def __init__(self):
            EClient.__init__(self, self)
            self.ready = threading.Event()
            self.done = threading.Event()
            self.value = None
            self.failure = None
            self.quote = {}
            self.bars = []

        def nextValidId(self, orderId):
            self.ready.set()

        def connectionClosed(self):
            if not self.done.is_set():
                self.failure = "gateway"
                self.done.set()
                self.ready.set()

        def error(self, reqId, *details):
            # Recent SDK releases insert an error timestamp before the code.
            code = details[1] if len(details) > 1 and isinstance(details[1], int) else details[0]
            if code in (502, 503, 504, 326):
                self.connectionClosed()
            elif reqId == 1 and code != 10167:
                if code in (354, 2188, 10089, 10168, 10186):
                    self.failure = "permission"
                elif code == 162 and any("permission" in str(value).lower() for value in details):
                    self.failure = "permission"
                elif code in (10090, 10197) and operation == "quote":
                    # Partial data can still arrive after an entitlement warning.
                    return
                else:
                    self.failure = "unavailable"
                self.done.set()

        def symbolSamples(self, reqId, descriptions):
            self.value = []
            for description in descriptions:
                contract = description.contract
                if (contract.secType == "STK" and contract.currency == "USD"
                        and contract.primaryExchange in US_LISTINGS and contract.conId > 0):
                    self.value.append(dict(id=contract.conId, symbol=contract.symbol,
                                           name=getattr(contract, "description", "") or contract.symbol,
                                           exchange=contract.primaryExchange))
            self.done.set()

        def tickPrice(self, reqId, tickType, price, attrib):
            field = PRICE_TICKS.get(tickType)
            if field and math.isfinite(price) and price > 0:
                self.quote[field] = price

        def tickString(self, reqId, tickType, value):
            if tickType in (45, 88) and value.isascii() and value.isdigit():
                self.quote["time"] = int(value)

        def marketDataType(self, reqId, marketDataType):
            if marketDataType in STATES:
                self.quote["status"] = STATES[marketDataType]

        def historicalData(self, reqId, bar):
            self.bars.append(dict(day=bar.date, open=bar.open, high=bar.high, low=bar.low, close=bar.close))

        def historicalDataEnd(self, reqId, start, end):
            self.value = self.bars
            self.done.set()

    return Client()


def request(port, operation, argument):
    api = load_api()
    client = client_for(operation, api)
    try:
        client.connect("127.0.0.1", port, 10_000 + secrets.randbelow(1_000_000))
        threading.Thread(target=client.run, daemon=True).start()
        if not client.ready.wait(4) or client.failure:
            return {"error": "gateway"}
        if operation == "search":
            client.reqMatchingSymbols(1, argument)
        else:
            contract = api[1]()
            contract.conId = int(argument)
            contract.secType = "STK"
            contract.exchange = "SMART"
            contract.currency = "USD"
            if operation == "candles":
                client.reqHistoricalData(1, contract, "", "2 M", "1 day", "TRADES", 1, 1, False, [])
            elif operation == "quote":
                # IBKR prioritizes an available live feed even when delayed-frozen was requested.
                client.reqMarketDataType(4)
                client.reqMktData(1, contract, "", False, False, [])
                until = time.monotonic() + 6
                while time.monotonic() < until and not client.done.wait(0.1):
                    if "last" in client.quote and "status" in client.quote:
                        client.done.wait(0.35)
                        break
                if "last" in client.quote:
                    return {"data": client.quote}
                return {"error": client.failure or "noQuote"}
        if client.done.wait(7) and client.failure is None:
            return {"data": client.value}
        return {"error": client.failure or "unavailable"}
    finally:
        client.disconnect()


if __name__ == "__main__":
    signal.alarm(13)
    try:
        result = request(int(sys.argv[1]), sys.argv[2], sys.argv[3])
    except ImportError:
        result = {"error": "missingSDK"}
    except (OSError, ValueError, IndexError):
        result = {"error": "gateway"}
    print(json.dumps(result, allow_nan=False))
