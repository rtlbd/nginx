#!/usr/bin/env python3
"""Makes one HTTP/3 request and prints the status and response headers.

Usage: h3_check.py HOST PORT [PATH]

Certificate verification is off, because the image's default certificate is
self-signed. Exits non-zero unless the response status is 200.
Requires: pip install aioquic
"""
import asyncio
import socket
import ssl
import sys

from aioquic.asyncio.protocol import QuicConnectionProtocol
from aioquic.h3.connection import H3_ALPN, H3Connection
from aioquic.h3.events import DataReceived, HeadersReceived
from aioquic.quic.configuration import QuicConfiguration
from aioquic.quic.connection import QuicConnection


class H3Client(QuicConnectionProtocol):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self._http = H3Connection(self._quic)
        self._done = asyncio.get_running_loop().create_future()
        self.headers = {}
        self.body = b""

    def quic_event_received(self, event):
        for http_event in self._http.handle_event(event):
            if isinstance(http_event, HeadersReceived):
                self.headers.update(
                    (k.decode(), v.decode()) for k, v in http_event.headers
                )
            elif isinstance(http_event, DataReceived):
                self.body += http_event.data
            if getattr(http_event, "stream_ended", False) and not self._done.done():
                self._done.set_result(None)

    async def get(self, authority, path):
        stream_id = self._quic.get_next_available_stream_id()
        self._http.send_headers(
            stream_id,
            [
                (b":method", b"GET"),
                (b":scheme", b"https"),
                (b":authority", authority.encode()),
                (b":path", path.encode()),
                (b"user-agent", b"h3-check"),
            ],
            end_stream=True,
        )
        self.transmit()
        await asyncio.wait_for(self._done, timeout=10)


async def main(host, port, path):
    config = QuicConfiguration(is_client=True, alpn_protocols=H3_ALPN)
    config.verify_mode = ssl.CERT_NONE
    config.server_name = "localhost"

    # aioquic's own connect() needs an IPv6 socket; opening the endpoint here
    # keeps the check working on IPv4-only hosts.
    loop = asyncio.get_running_loop()
    infos = await loop.getaddrinfo(host, port, type=socket.SOCK_DGRAM)
    family, address = infos[0][0], infos[0][4]
    transport, client = await loop.create_datagram_endpoint(
        lambda: H3Client(QuicConnection(configuration=config)), family=family
    )
    try:
        client.connect(address)
        await client.wait_connected()
        await client.get(f"localhost:{port}", path)
    finally:
        client.close()
        transport.close()

    for name, value in client.headers.items():
        print(f"{name}: {value}")
    print(f"body: {len(client.body)} bytes over HTTP/3")
    return client.headers.get(":status") == "200"


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    request_path = sys.argv[3] if len(sys.argv) > 3 else "/"
    try:
        ok = asyncio.run(asyncio.wait_for(main(sys.argv[1], int(sys.argv[2]), request_path), 20))
    except Exception as exc:  # connection failure, timeout
        sys.exit(f"HTTP/3 request failed: {exc!r}")
    sys.exit(0 if ok else 1)
