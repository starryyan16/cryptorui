"""TLS relay exposing only the three public-market IBKR requests used by cryptorui."""

import hashlib
from hmac import compare_digest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from ipaddress import ip_address
from pathlib import Path
import re
import secrets
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import parse_qs, urlsplit

ROUTES = {"/market/search": "search", "/market/quote": "quote", "/market/candles": "candles"}


def market_request(path):
    if len(path) > 600:
        return None
    url = urlsplit(path)
    operation = ROUTES.get(url.path)
    arguments = parse_qs(url.query, keep_blank_values=True)
    if url.scheme or url.netloc or url.fragment or not operation or list(arguments) != ["value"]:
        return None
    values = arguments["value"]
    if len(values) != 1:
        return None
    argument = values[0].strip()
    if operation == "search":
        return (operation, argument) if 0 < len(argument) <= 80 and argument.isprintable() else None
    return (operation, argument) if re.fullmatch(r"[1-9][0-9]{0,15}", argument) else None


class MarketRelay(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, context, port, token, owner=None, query=None):
        super().__init__(address, MarketHandler)
        self.context = context
        self.port = port
        self.bearer = ("Bearer " + token).encode("ascii")
        self.slots = threading.BoundedSemaphore(6)
        self.last_requests = []
        self.lock = threading.Lock()
        self.query = query or self.query_ibkr
        if owner:
            threading.Thread(target=self.watch_owner, args=(owner,), daemon=True).start()

    def watch_owner(self, owner):
        import os
        while os.getppid() == owner:
            time.sleep(1)
        self.shutdown()

    def verify_request(self, request, client_address):
        ip = ip_address(client_address[0])
        return ip.is_private or ip.is_link_local

    def process_request(self, request, client_address):
        if self.slots.acquire(blocking=False):
            super().process_request(request, client_address)
        else:
            self.shutdown_request(request)

    def process_request_thread(self, request, client_address):
        try:
            request.settimeout(5)
            secure = self.context.wrap_socket(request, server_side=True)
            super().process_request_thread(secure, client_address)
        except OSError:
            request.close()
        finally:
            self.slots.release()

    def allows_query(self):
        with self.lock:
            now = time.monotonic()
            self.last_requests = [when for when in self.last_requests if when > now - 1]
            if len(self.last_requests) >= 5:
                return False
            self.last_requests.append(now)
            return True

    def query_ibkr(self, operation, argument):
        bridge = Path(__file__).with_name("ibkr_market.py")
        try:
            reply = subprocess.run([sys.executable, "-B", "-E", str(bridge), str(self.port), operation, argument],
                                   capture_output=True, timeout=16)
            if reply.returncode == 0 and 0 < len(reply.stdout) <= 131_072:
                return reply.stdout
        except (OSError, subprocess.TimeoutExpired):
            pass
        return b'{"error":"unavailable"}'


class MarketHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        sender = self.headers.get("Authorization", "").encode("utf-8")
        if not compare_digest(sender, self.server.bearer):
            self.send_error(401)
            return
        try:
            query = market_request(self.path)
        except ValueError:
            query = None
        if query is None:
            self.send_error(400)
            return
        if not self.server.allows_query():
            self.send_error(429)
            return
        content = self.server.query(*query)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(content)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(content)

    def log_message(self, *args):
        pass


def identity(directory, host):
    cert, key = directory / "cert.pem", directory / "key.pem"
    subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256",
                    "-days", "7", "-subj", "/CN=" + host, "-keyout", str(key), "-out", str(cert)],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(str(cert), str(key))
    return context, hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest()


def serve(tws_port, owner):
    host = subprocess.check_output(["/usr/sbin/scutil", "--get", "LocalHostName"], text=True).strip() + ".local"
    if not re.fullmatch(r"[A-Za-z0-9-]+\.local", host):
        raise ValueError("Invalid local hostname")
    with tempfile.TemporaryDirectory(prefix="cryptorui-ibkr-") as folder:
        context, pin = identity(Path(folder), host)
    token = secrets.token_hex(32)
    with MarketRelay(("0.0.0.0", 0), context, tws_port, token, owner) as server:
        port = server.server_address[1]
        print(f"cryptorui-ibkr-1|{host}|{port}|{pin}|{token}", flush=True)
        server.serve_forever(poll_interval=0.5)


if __name__ == "__main__":
    serve(int(sys.argv[1]), int(sys.argv[2]))
