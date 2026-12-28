"""Pinned Osmo Client adapter. Use scripts/osmo.sh, not a network-facing server."""
import argparse
import json
import sys
import threading
import time

import osmo_client
from camlink import datalink
from client import app as client_app, server
import advanced
from controls import controls, model_id
from motion import Bench


class SessionRegistry(client_app.CameraRegistry):
    """Keep the pinned client's normal pairing flow without opening cameras.json."""
    def __init__(self):
        self._lock = threading.Lock()
        self.cameras = []
        self.networks = {}

    def _save(self):
        # The upstream mutators already updated the in-memory tables.
        pass


class LocalServer(server._Server):
    """Keep all upstream camera controls and the live monitor on loopback."""
    def __init__(self, address, handler):
        class Local(handler):
            def valid(self):
                host = f"127.0.0.1:{self.server.server_port}"
                origin = self.headers.get("Origin")
                return (self.headers.get("Host") == host and origin in (None, "http://" + host)
                        and self.headers.get("Sec-Fetch-Site") in (None, "none", "same-origin"))

            def do_GET(self):
                if not self.valid():
                    return self.send_error(403)
                if self.path == "/cue":
                    return self._json(self.server.bench.status())
                if self.path == "/cue/controls":
                    bench = self.server.bench
                    with bench.lock:
                        before = bench.status()["session"]
                        panel = controls(bench.app)
                        if panel["session"] != before:
                            return self._bad("camera changed")
                    return self._json(panel)
                super().do_GET()

            def do_POST(self):
                if not self.valid():
                    return self.send_error(403)
                bench = self.server.bench
                if self.path == "/cue":
                    if self.headers.get("X-CuePivot") != "1":
                        return self.send_error(403)
                    try:
                        data = self._body()
                        if not isinstance(data, dict) or len(data) > 5:
                            raise ValueError()
                        ok = bench.handle(data)
                    except (TypeError, ValueError, KeyError):
                        return self._bad("invalid request")
                    return self._json(dict(ok=ok, **bench.status()))
                if self.path == "/api/media/delete":
                    return self.send_error(403)
                with bench.commands:
                    if bench.status()["armed"]:
                        return self._bad("stop CuePivot before using camera controls")
                    native = self.headers.get("X-CuePivot") == "1"
                    session = self.headers.get("X-Cue-Session")
                    if native:
                        state = bench.app.state.snapshot()
                        if (session != bench.status()["session"] or not model_id(bench.app)
                                or bench.app.link != "on" or not state["connected"] or not state["fresh"]
                                or state["playback"] or state["media_mode"]):
                            return self._bad("camera changed")
                    if self.path == "/api/advanced":
                        if not native:
                            return self.send_error(403)
                        try:
                            ok = advanced.perform(bench, self._body(), session)
                        except (TypeError, ValueError, KeyError):
                            ok = False
                        return self._json(dict(ok=ok))
                    super().do_POST()

        super().__init__(address, Local)


def start_server(app, port):
    # The upstream server factory creates the handler as a local class.
    # Attach the bench before serve_forever starts, not on the first request.
    class BoundServer(LocalServer):
        bench = app.bench

    previous = server._Server
    try:
        server._Server = BoundServer
        return server.start_server(app, port)
    finally:
        server._Server = previous


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--bench", action="store_true", help="enable one-shot bench moves")
    parser.add_argument("--no-browser", action="store_true")
    parser.add_argument("--no-delete", action="store_true")
    args = parser.parse_args()

    class Client(osmo_client.App):
        def __init__(self):
            super().__init__()
            self.bench = Bench(self, enabled=args.bench)
            threading.Thread(target=self.watch, daemon=True).start()

        def watch(self):
            while True:
                time.sleep(.05)
                try:
                    self.bench.check()
                except Exception:
                    self.bench.cancel()

    class Link(datalink.Datalink):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, **kwargs)
            previous = self.on_message
            app = getattr(previous, "__self__", None)
            if isinstance(app, Client):
                def dispatch(message):
                    if app.datalink is self:
                        previous(message)
                        app.bench.report(self, message)
                self.on_message = dispatch

        def _resend(self):
            # Never let a transport retry replay a timed move after stop.
            if not args.bench:
                super()._resend()

    client_app.CameraRegistry = SessionRegistry
    osmo_client.App = Client
    osmo_client.start_server = start_server
    datalink.Datalink = Link
    sys.argv = ["osmo_client.py", "--off", "--port", "8091"]
    if args.no_browser:
        sys.argv.append("--no-browser")
    if args.no_delete:
        sys.argv.append("--no-delete")
    osmo_client.main()


if __name__ == "__main__":
    main()
