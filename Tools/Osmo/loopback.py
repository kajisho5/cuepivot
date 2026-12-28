"""Drive the Swift monitor from an ephemeral UDP peer and inspect the fake camera."""
import os
import socket
import struct
import subprocess
import threading
import time

from launch import start_server
from test_bridge import Fixture


def block(name, value=b""):
    return struct.pack(">H2x4s", 8 + len(value), name) + value


def send_events(sock, peer, app, done):
    def packet(seq, data):
        sock.sendto(struct.pack(">HH6xH", 0x800 | (12 + len(data)), 0x8001, seq) + data, peer)
        ack, sender = sock.recvfrom(2048)
        assert sender == peer and len(ack) == 12 and ack[:2] == b"\x80\x0c"
        assert int.from_bytes(ack[4:6], "big") == seq

    sock.sendto(bytes.fromhex("1014000100000000000000000200000000000000"), peer)
    ack, _ = sock.recvfrom(2048)
    assert ack[:6] == bytes.fromhex("800c00010000")
    dump = block(b"_MAC", bytes([100, 0, 0, 0])) + block(b"MRcS", bytes(4))
    dump += block(b"_pin", b"Simulated ATEM".ljust(40, b"\0") + b"\1")
    dump += block(b"MPrp", struct.pack(">HBBHH", 1, 1, 0, 4, 0) + b"Near")
    packet(1, dump + block(b"MRPr", bytes(4)) + block(b"InCm"))
    while not done.wait(.01):
        if app.bench.lease:
            break
    if done.is_set():
        return
    # Let the arm response reach the UI before signaling the wait.
    time.sleep(.10)
    wait = block(b"MRPr", bytes([3, 0, 0, 1]))
    packet(2, wait)
    packet(2, wait)
    packet(3, wait)


def main():
    app = Fixture()
    server = start_server(app, 0)
    done = threading.Event()
    errors = []

    def switcher():
        try:
            hello, peer = sock.recvfrom(2048)
            assert hello[:2] == b"\x10\x14"
            send_events(sock, peer, app, done)
        except Exception as exc:
            errors.append(exc)

    def camera():
        while not done.wait(.05):
            with app.bench.lock:
                app.now += .05
                app.pose()
                app.bench.check()

    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        sock.settimeout(15)
        env = dict(os.environ, CUE_TEST_HTTP=str(server.server_port), CUE_TEST_UDP=str(sock.getsockname()[1]))
        try:
            subprocess.run(["swift", "build", "--build-tests"], check=True, timeout=240)
            threading.Thread(target=switcher, daemon=True).start()
            threading.Thread(target=camera, daemon=True).start()
            subprocess.run(["swift", "test", "--skip-build", "--filter", "pairedLoopback"],
                           env=env, check=True, timeout=35)
            if errors:
                raise errors[0]
            assert len(app.datalink.moves) == 2, app.datalink.moves
            assert app.datalink.moves[0][0:2] == (4, 20)
            assert app.datalink.moves[1][0:2] == (2, 184)
            assert app.options_sent == [(30, b"\x04\x00")], app.options_sent
        finally:
            done.set()
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    main()
