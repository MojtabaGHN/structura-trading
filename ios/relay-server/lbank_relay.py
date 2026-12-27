#!/usr/bin/env python3
"""
Minimal, zero-dependency LBank Futures static-IP relay server for Debian 13.

Routes authenticated requests from the Structura iOS app strictly to
https://lbkperp.lbank.com/cfd/openApi/v1/... so LBank sees this server's
static IP. Signing stays on the iPhone — no LBank Secret Key is stored here.
"""

from __future__ import annotations

import base64
import hmac
import http.server
import json
import os
import posixpath
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

VERSION = "1.0.1"
LBANK_ORIGIN = "https://lbkperp.lbank.com"
ALLOWED_PATH_PREFIX = "/cfd/openApi/v1/"
ALLOWED_METHODS = {"GET", "POST"}
ALLOWED_FORWARD_HEADERS = {
    "content-type",
    "timestamp",
    "signature_method",
    "echostr",
}
MAX_BODY_BYTES = 64 * 1024
REQUEST_TIMEOUT_SECONDS = 20

RELAY_HOST = os.environ.get("RELAY_HOST", "::")
RELAY_PORT = int(os.environ.get("RELAY_PORT", "8787"))
RELAY_TOKEN = os.environ.get("RELAY_TOKEN", "").strip()
OUTBOUND_FAMILY = os.environ.get("RELAY_OUTBOUND_FAMILY", "ipv4").strip().lower()

if len(RELAY_TOKEN) < 16:
    print(
        "ERROR: RELAY_TOKEN must be set (minimum 16 characters). "
        "Generate one with: openssl rand -hex 32",
        file=sys.stderr,
    )
    sys.exit(1)

# Optional outbound IP cache (refreshed every 5 minutes)
_ip_cache: dict[str, tuple[float, str | None]] = {}
IP_CACHE_TTL = 300.0


def _force_address_family() -> None:
    """Optionally force urllib/socket outbound DNS resolution to IPv4 or IPv6."""
    if OUTBOUND_FAMILY not in ("ipv4", "ipv6"):
        return
    target = socket.AF_INET if OUTBOUND_FAMILY == "ipv4" else socket.AF_INET6
    orig_getaddrinfo = socket.getaddrinfo

    def filtered_getaddrinfo(
        host: Any,
        port: Any,
        family: int = 0,
        type: int = 0,
        proto: int = 0,
        flags: int = 0,
    ) -> list[Any]:
        return orig_getaddrinfo(host, port, target, type, proto, flags)

    socket.getaddrinfo = filtered_getaddrinfo  # type: ignore[assignment]


_force_address_family()


def _fetch_public_ip(url: str, cache_key: str) -> str | None:
    now = time.monotonic()
    cached = _ip_cache.get(cache_key)
    if cached and (now - cached[0]) < IP_CACHE_TTL:
        return cached[1]
    try:
        req = urllib.request.Request(url, headers={"User-Agent": f"StructuraRelay/{VERSION}"})
        with urllib.request.urlopen(req, timeout=5) as resp:
            if 200 <= resp.status < 300:
                ip = resp.read(128).decode("utf-8", errors="ignore").strip()
                if ip and len(ip) <= 64 and "\n" not in ip:
                    _ip_cache[cache_key] = (now, ip)
                    return ip
    except Exception:
        pass
    _ip_cache[cache_key] = (now, None)
    return None


def _get_outbound_ips() -> tuple[str | None, str | None]:
    if OUTBOUND_FAMILY == "ipv4":
        return _fetch_public_ip("https://api4.ipify.org", "ipv4"), None
    if OUTBOUND_FAMILY == "ipv6":
        return None, _fetch_public_ip("https://api6.ipify.org", "ipv6")
    ipv4 = _fetch_public_ip("https://api4.ipify.org", "ipv4")
    ipv6 = _fetch_public_ip("https://api6.ipify.org", "ipv6")
    return ipv4, ipv6


def _preferred_outbound_ip(ipv4: str | None, ipv6: str | None) -> str | None:
    if OUTBOUND_FAMILY == "ipv4":
        return ipv4
    if OUTBOUND_FAMILY == "ipv6":
        return ipv6
    return ipv4 or ipv6


def _check_lbank_connectivity() -> tuple[bool, int | None, int | None]:
    start = time.monotonic()
    url = f"{LBANK_ORIGIN}/cfd/openApi/v1/pub/getTime"
    try:
        req = urllib.request.Request(url, headers={"User-Agent": f"StructuraRelay/{VERSION}"})
        with urllib.request.urlopen(req, timeout=8) as resp:
            latency_ms = max(1, int((time.monotonic() - start) * 1000))
            body = resp.read(4096)
            if not (200 <= resp.status < 300):
                return False, latency_ms, None
            server_ts: int | None = None
            try:
                parsed = json.loads(body.decode("utf-8"))
                raw_data = parsed.get("data")
                if isinstance(raw_data, (int, float)):
                    server_ts = int(raw_data)
                elif isinstance(raw_data, str) and raw_data.isdigit():
                    server_ts = int(raw_data)
            except Exception:
                pass
            return True, latency_ms, server_ts
    except Exception:
        latency_ms = max(1, int((time.monotonic() - start) * 1000))
        return False, latency_ms, None


def _is_valid_lbank_path(raw_path: str) -> bool:
    if not raw_path.startswith(ALLOWED_PATH_PREFIX):
        return False
    if ".." in raw_path or "\\" in raw_path or "@" in raw_path or "?" in raw_path or "#" in raw_path:
        return False
    normalized = posixpath.normpath(raw_path)
    return normalized.startswith(ALLOWED_PATH_PREFIX)


class RelayHandler(http.server.BaseHTTPRequestHandler):
    server_version = f"StructuraLBankRelay/{VERSION}"

    def log_message(self, format: str, *args: Any) -> None:
        # Never log query strings, tokens, or request bodies.
        timestamp = time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime())
        print(f"[{timestamp}] {self.client_address[0]} {format % args}", flush=True)

    def _send_json(self, status_code: int, payload: dict[str, Any], extra_headers: dict[str, str] | None = None) -> None:
        raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status_code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(raw)))
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(raw)

    def _is_authorized(self) -> bool:
        header = self.headers.get("Authorization", "")
        if not header.startswith("Bearer "):
            return False
        provided = header[7:].strip()
        if not provided:
            return False
        return hmac.compare_digest(provided, RELAY_TOKEN)

    def do_GET(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        if parsed.path != "/health":
            self._send_json(404, {"ok": False, "error": "Not found"})
            return

        if not self._is_authorized():
            # Expose only minimal online status without leaking IPs or probing LBank.
            self._send_json(
                200,
                {
                    "ok": True,
                    "status": "online",
                    "auth_required": True,
                    "authenticated": False,
                    "version": VERSION,
                },
            )
            return

        ipv4, ipv6 = _get_outbound_ips()
        preferred_ip = _preferred_outbound_ip(ipv4, ipv6)
        lb_ok, lb_latency, lb_time = _check_lbank_connectivity()

        self._send_json(
            200,
            {
                "ok": True,
                "status": "online",
                "auth_required": True,
                "authenticated": True,
                "outbound_family": OUTBOUND_FAMILY,
                "outbound_ip": preferred_ip,
                "outbound_ipv4": ipv4,
                "outbound_ipv6": ipv6,
                "lbank_reachable": lb_ok,
                "lbank_latency_ms": lb_latency,
                "lbank_server_time_ms": lb_time,
                "version": VERSION,
            },
        )

    def do_POST(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        if parsed.path != "/v1/lbank/proxy":
            self._send_json(404, {"ok": False, "error": "Not found"})
            return

        if not self._is_authorized():
            self._send_json(401, {"ok": False, "error": "Unauthorized"})
            return

        try:
            content_length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            self._send_json(400, {"ok": False, "error": "Invalid Content-Length"})
            return

        if content_length <= 0 or content_length > MAX_BODY_BYTES:
            self._send_json(400, {"ok": False, "error": "Invalid request size"})
            return

        try:
            raw_body = self.rfile.read(content_length)
            envelope = json.loads(raw_body.decode("utf-8"))
        except Exception:
            self._send_json(400, {"ok": False, "error": "Invalid JSON body"})
            return

        method = str(envelope.get("method", "GET")).upper()
        path = str(envelope.get("path", ""))
        query = envelope.get("query") or {}
        headers_in = envelope.get("headers") or {}
        body_b64 = envelope.get("body_base64")

        if method not in ALLOWED_METHODS:
            self._send_json(400, {"ok": False, "error": "Unsupported HTTP method"})
            return
        if not _is_valid_lbank_path(path):
            self._send_json(403, {"ok": False, "error": "Path not allowed"})
            return
        if not isinstance(query, dict) or not isinstance(headers_in, dict):
            self._send_json(400, {"ok": False, "error": "Invalid query or headers"})
            return

        target_url = f"{LBANK_ORIGIN}{path}"
        if query:
            safe_query = {str(k): str(v) for k, v in query.items()}
            target_url = f"{target_url}?{urllib.parse.urlencode(safe_query)}"

        forward_headers = {"User-Agent": f"StructuraRelay/{VERSION}"}
        for k, v in headers_in.items():
            lk = str(k).lower()
            if lk in ALLOWED_FORWARD_HEADERS:
                forward_headers[str(k)] = str(v)

        upstream_body: bytes | None = None
        if method == "POST" and body_b64:
            try:
                upstream_body = base64.b64decode(str(body_b64), validate=True)
            except Exception:
                self._send_json(400, {"ok": False, "error": "Invalid body_base64"})
                return

        start = time.monotonic()
        upstream_req = urllib.request.Request(
            target_url,
            data=upstream_body,
            headers=forward_headers,
            method=method,
        )

        try:
            with urllib.request.urlopen(upstream_req, timeout=REQUEST_TIMEOUT_SECONDS) as resp:
                resp_status = resp.status
                resp_bytes = resp.read(2 * 1024 * 1024)
        except urllib.error.HTTPError as err:
            resp_status = err.code
            resp_bytes = err.read(2 * 1024 * 1024)
        except Exception as err:
            self._send_json(502, {"ok": False, "error": f"Upstream LBank error: {err}"})
            return

        latency_ms = max(1, int((time.monotonic() - start) * 1000))
        ipv4, ipv6 = _get_outbound_ips()
        preferred_ip = _preferred_outbound_ip(ipv4, ipv6)
        extra_headers = {"X-Relay-Outbound-IP": preferred_ip} if preferred_ip else None

        self._send_json(
            200,
            {
                "ok": 200 <= resp_status < 300,
                "status": resp_status,
                "body_base64": base64.b64encode(resp_bytes).decode("ascii"),
                "outbound_ip": preferred_ip,
                "relay_latency_ms": latency_ms,
            },
            extra_headers=extra_headers,
        )


class DualStackHTTPServer(http.server.ThreadingHTTPServer):
    address_family = socket.AF_INET6

    def server_bind(self) -> None:
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()


def main() -> None:
    if ":" in RELAY_HOST:
        server: http.server.ThreadingHTTPServer = DualStackHTTPServer((RELAY_HOST, RELAY_PORT), RelayHandler)
    else:
        server = http.server.ThreadingHTTPServer((RELAY_HOST, RELAY_PORT), RelayHandler)

    print(
        f"Structura LBank Relay v{VERSION} listening on [{RELAY_HOST}]:{RELAY_PORT} "
        f"(outbound family: {OUTBOUND_FAMILY})",
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
