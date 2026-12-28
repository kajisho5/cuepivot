"""No real device, identifiers or recordings. Uses the pinned upstream HTTP implementation."""
import json
import struct
import threading
import unittest
import urllib.error
import urllib.request
from types import SimpleNamespace

import osmo_client
from camlink import camera as cam
from controls import controls
from launch import start_server
from motion import Bench


class FakeLink:
    def __init__(self):
        self.moves = []
        self.ready = threading.Event()
        self.ready.set()
        self.stopped = threading.Event()

    def send(self, *args):
        self.moves.append(args)


class Fixture(osmo_client.App):
    def __init__(self):
        super().__init__()
        self.target = "SIMULATED"
        self.link = "on"
        self.registry = SimpleNamespace(get=lambda _: {"model_id": 34})
        self.datalink = FakeLink()
        self.now = 10.
        self.bench = Bench(self, enabled=True, clock=lambda: self.now)
        self.state.connected = True
        self.state.capture_mode = lambda: 1
        self.state.capabilities = lambda: (1, {"camcap_base": [1, 2], "camcap_iso": [1, 2]})
        self.state.snapshot = lambda: dict(fresh=True, connected=True, playback=False, media_mode=False,
                                          capture_mode=1, image={"color": 0}, settings={})
        self.options_sent = []
        self.pose()

    def pose(self, yaw=100, pitch=1500, tilt=10, zoom=217, size=50, mode=2):
        data = bytearray(size)
        struct.pack_into("<h2xh14xh", data, 0, pitch, yaw, -tilt)
        data[6] = mode << 6
        self.bench.report(self.datalink, SimpleNamespace(command=(4, 5), payload=data))
        if zoom:
            data = bytes(11) + b"\x0e\x00cam_lens_state" + bytes(6) + struct.pack("<H14xH", 16, zoom)
            self.bench.report(self.datalink, SimpleNamespace(command=(0, 0x99), payload=data))

    def set_setting(self, command, data):
        self.options_sent.append((command, data))
        return {"ok": True}


class BridgeTests(unittest.TestCase):
    def setUp(self):
        self.app = Fixture()
        self.bench = self.app.bench
        self.session = self.bench.session
        self.link = self.app.datalink

    def action(self, action, number=1):
        return self.bench.handle(dict(action=action, number=number, session=self.session, lease="test"))

    def begin(self):
        self.assertTrue(self.action("capture"))
        self.app.pose(yaw=0)
        self.assertTrue(self.action("arm"))
        self.assertTrue(self.action("recall"))

    def test_native_position_once_and_stale_lease(self):
        self.begin()
        self.assertFalse(self.action("recall"))
        self.assertEqual(self.link.moves[0], (4, 20, struct.pack("<hhhBB", 100, 0, 1500, 5, 20), 4, 0))
        self.assertEqual(self.link.moves[1], (2, 184, cam.zoom_payload(1)))
        self.app.now += .81
        self.bench.check()
        self.assertEqual(self.link.moves[-2][2], struct.pack("<hhhBB", 0, 0, 0, 4, 1))
        self.assertEqual(self.link.moves[-1][2], cam.ZOOM_STOP)
        self.assertFalse(self.action("pulse"))
        self.assertFalse(self.action("recall"))
        self.assertEqual(len(self.link.moves), 4)

    def test_reconnect_invalidates_slots(self):
        self.begin()
        self.app.datalink = FakeLink()
        self.app.pose()
        self.assertEqual(self.bench.status()["slots"], {})
        self.assertFalse(self.action("recall"))
        self.assertFalse(self.app.datalink.moves)

    def test_invalid_modes(self):
        for args in ({"size": 49}, {"mode": 1}, {"yaw": -800}, {"pitch": 1900}):
            self.app.pose(**args)
            self.assertFalse(self.action("capture"))
        self.app.pose()
        self.bench.enabled = False
        self.assertTrue(self.action("capture"))
        self.assertFalse(self.action("arm"))
        self.assertFalse(self.link.moves)

    def test_arrival_needs_lens_report(self):
        self.begin()
        for i in range(12):
            self.app.now += .1
            self.app.pose(zoom=None if i < 6 else 217)
            self.action("pulse")
            if i < 6:
                self.assertTrue(self.bench.moving)
        self.assertFalse(self.bench.lease)
        self.assertIn("目標値を観測", self.bench.note)
        self.assertEqual(len(self.link.moves), 2)

    def test_connection_setting_and_fallbacks(self):
        self.assertEqual(controls(self.app)["info"]["接続設定"], ["カメラ Wi-Fi"])
        self.app.registry.get = lambda _: {"model_id": 34, "network": "PRIVATE_NETWORK"}
        self.app.state.capabilities = lambda: (0, {})
        panel = controls(self.app)
        self.assertEqual(panel["info"]["接続設定"], ["共有 Wi-Fi"])
        self.assertNotIn("PRIVATE_NETWORK", json.dumps(panel))
        self.assertIn("ISO（参考）", panel["groups"])
        self.assertIn("撮影モード（参考）", panel["groups"])

    def test_options_and_loopback(self):
        panel = controls(self.app)
        self.assertIn("ISO", panel["groups"])
        self.assertNotIn("SIMULATED", json.dumps(panel))
        server = start_server(self.app, 0)
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        root = f"http://127.0.0.1:{server.server_port}"
        def get(path, body=None, **kwargs):
            req = urllib.request.Request(root + path, data=body, headers=kwargs)
            with urllib.request.urlopen(req, timeout=2) as reply:
                return json.load(reply)
        self.assertTrue(get("/cue")["position"])
        self.assertEqual(get("/cue/controls")["groups"], panel["groups"])
        with self.assertRaises(urllib.error.HTTPError):
            get("/api/photo", b"{}", Origin="https://invalid.example")
        with self.assertRaises(urllib.error.HTTPError):
            get("/cue", b"{}")
        headers = {"X-CuePivot": "1", "X-Cue-Session": self.session}
        self.assertTrue(get("/api/exposure/manual", b"{}", **headers)["ok"])
        self.assertEqual(self.app.options_sent, [(30, b"\x04\x00")])
        self.begin()
        with self.assertRaises(urllib.error.HTTPError):
            get("/api/exposure/auto", b"{}", **headers)


if __name__ == "__main__":
    unittest.main()
