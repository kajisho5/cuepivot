"""No real device, identifiers or recordings. Uses the pinned upstream HTTP implementation."""
import json
import random
import struct
import threading
import unittest
import urllib.error
import urllib.request
from types import SimpleNamespace
from unittest.mock import patch

import advanced
import osmo_client
from camlink import camera as cam
from controls import controls, matches
from launch import start_server, SessionRegistry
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
        with patch("client.app.CameraRegistry", SessionRegistry):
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

    def test_expired_lens_and_oversize_move(self):
        self.app.now += 6
        self.app.pose(zoom=None)
        self.assertFalse(self.action("capture"))
        self.app.pose()
        self.assertTrue(self.action("capture"))
        self.app.pose(yaw=401)
        self.assertTrue(self.action("arm"))
        self.assertFalse(self.action("recall"))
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

    def test_late_arm_and_old_stop_cannot_change_new_lease(self):
        self.assertTrue(self.action("capture"))
        self.assertFalse(self.action("stop"))
        self.assertFalse(self.action("arm"))
        self.assertTrue(self.bench.handle(dict(action="arm", session=self.session, lease="next")))
        self.assertFalse(self.action("stop"))
        self.assertEqual(self.bench.lease, "next")
        self.assertFalse(self.action("recall"))
        self.assertFalse(self.link.moves)

    def test_missing_pose_then_late_recovery_never_completes(self):
        self.begin()
        self.app.now += .31
        self.app.pose()
        self.assertIsNone(self.bench.lease)
        self.assertEqual(len(self.link.moves), 4)
        self.assertFalse(self.action("arm"))
        self.assertEqual(self.bench.note, "停止未確認")

    def test_orientation_mismatch_cannot_claim_arrival(self):
        self.begin()
        for _ in range(51):
            self.app.now += .1
            self.app.pose(pitch=1550)
            self.action("pulse")
        self.assertEqual(self.bench.note, "到達未確認・停止未確認")
        self.assertIsNone(self.bench.lease)
        self.assertEqual(len(self.link.moves), 4)

    def test_link_changes_between_commands(self):
        self.assertTrue(self.action("capture"))
        self.assertTrue(self.action("arm"))
        def replace(*args):
            self.link.moves.append(args)
            self.app.datalink = FakeLink()
        self.link.send = replace
        self.assertFalse(self.action("recall"))
        self.assertNotIn((2, 184, cam.zoom_payload(1)), self.link.moves)
        self.assertFalse(self.app.datalink.moves)
        self.assertFalse(self.bench.status()["slots"])

    def test_stale_zoom_blocks_recall_and_explains_why(self):
        self.assertTrue(self.action("capture"))
        self.assertTrue(self.action("arm"))
        for _ in range(52):
            self.app.now += .1
            self.app.pose(zoom=None)
            self.action("pulse")
        self.assertFalse(self.action("recall"))
        self.assertFalse(self.link.moves)
        self.assertIn("倍率", self.bench.status()["reason"])

    def test_one_thousand_sessions_with_late_commands(self):
        """200 trials per scenario. Keep the seed fixed for repeatable timing."""
        rng = random.Random(932801)
        previous = None
        for index in range(1000):
            scenario = ("cancel", "stop", "silence", "reconnect", "arrival")[index % 5]
            with self.subTest(index=index, scenario=scenario):
                link = self.app.datalink = FakeLink()
                self.app.now += 2
                self.app.pose()
                token = dict(session=self.bench.status()["session"], lease=str(index), number=1)

                def send(action):
                    return self.bench.handle(dict(token, action=action))

                self.assertTrue(send("capture"))
                self.assertTrue(send("arm"))
                if previous:
                    self.assertFalse(self.bench.handle(dict(previous, action="stop")))
                    self.assertFalse(self.bench.handle(dict(previous, action="recall")))
                previous = token
                if scenario == "cancel":
                    self.assertTrue(send("stop"))
                    self.assertFalse(send("arm"))
                    self.assertFalse(send("recall"))
                    self.assertFalse(link.moves)
                    continue

                self.app.pose(yaw=rng.randint(0, 75))
                self.assertTrue(send("recall"))
                for _ in range(rng.randint(1, 10)):
                    self.assertFalse(send("recall"))
                    self.app.now += rng.uniform(.02, .14)
                    self.app.pose(yaw=rng.randint(0, 75))
                    self.assertTrue(send("pulse"))

                if scenario == "stop":
                    self.assertTrue(send("stop"))
                elif scenario == "silence":
                    self.app.now += rng.uniform(.32, 1.1)
                    self.app.pose()
                elif scenario == "reconnect":
                    self.app.datalink = FakeLink()
                    self.app.pose()
                    self.assertFalse(self.app.datalink.moves)
                    self.assertFalse(self.bench.slots)
                else:
                    for _ in range(16):
                        self.app.now += .06
                        self.app.pose()
                        send("pulse")

                self.assertIsNone(self.bench.lease)
                for late in ("recall", "arm", "pulse"):
                    self.assertFalse(send(late))
                self.assertEqual(len(link.moves), 2 if scenario == "arrival" else 4)
                self.assertEqual("目標値" in self.bench.note, scenario == "arrival")
                if scenario != "arrival":
                    self.assertEqual(link.moves[-1][2], cam.ZOOM_STOP)

    def test_connection_setting_and_fallbacks(self):
        self.assertEqual(controls(self.app)["info"]["接続設定"], ["カメラ Wi-Fi"])
        self.app.registry.get = lambda _: {"model_id": 34, "network": "PRIVATE_NETWORK"}
        self.app.state.capabilities = lambda: (0, {})
        panel = controls(self.app)
        self.assertEqual(panel["info"]["接続設定"], ["共有 Wi-Fi"])
        self.assertNotIn("PRIVATE_NETWORK", json.dumps(panel))
        self.assertIn("ISO（参考）", panel["groups"])
        self.assertIn("撮影モード（参考）", panel["groups"])

    def test_action_menu_cannot_recall_or_send_pocket_settings(self):
        self.app.registry.get = lambda _: {"model_id": 0x14}
        panel = controls(self.app)
        self.assertIn("撮影", panel["groups"])
        self.assertFalse(any("ジンバル" in group or "音声" in group for group in panel["groups"]))
        self.assertIsNone(self.bench.status()["position"])
        self.assertFalse(self.action("capture"))
        with self.assertRaises(ValueError):
            advanced.perform(self.bench, {"key": "channel"}, self.session)

    def test_typed_reads_verify_writes(self):
        calls = []
        values = {0x20: b"\x01", 0x3B: b"\x01\x02", 0x0F: b"\x06", 0x4C: b"\0",
                  0x39: bytes(range(5)) + b"\x01" + bytes(range(56))}

        def request(group, cmd, payload, **kwargs):
            self.assertEqual((group, cmd), (2, 0x8E))
            pid = payload[2]
            if payload[0] == 0:
                reply = b"\0" + payload + bytes([len(values[pid])]) + values[pid]
            else:
                calls.append(payload)
                values[pid] = payload[5:]
                reply = b"\0"
            return {"ok": True, "reply": reply.hex()}

        self.app.request = request
        for key, current, new in [("channel", 1, 2), ("focus_track", 2, 0), ("iso_limit", 6, 5),
                                  ("vocal", 0, 1), ("glamour", 1, 0)]:
            self.assertTrue(advanced.perform(self.bench, dict(key=key), self.session))
            self.assertTrue(advanced.perform(self.bench, dict(key=key, previous=current, value=new), self.session))
            self.assertEqual(self.bench.extra[key][1], new)
        self.assertEqual(calls[1], bytes.fromhex("01013b00020100"))
        self.assertEqual(values[0x39], bytes(range(5)) + b"\0" + bytes(range(56)))
        values[0x20] = b"\x03"  # another operator changed the channel
        self.assertFalse(advanced.perform(self.bench, dict(key="channel", value=1, previous=2), self.session))
        self.assertEqual(len(calls), 5)

    def test_dsp_and_invalid_replies(self):
        blob = bytearray(range(26))
        blob[2] = 0x18

        def request(group, cmd, payload, **kwargs):
            if cmd == 0x9F:
                blob[:] = payload
                return {"ok": True, "reply": "00"}
            self.assertEqual(cmd, 0xA0)
            return {"ok": True, "reply": "00" + blob.hex()}

        self.app.request = request
        self.assertTrue(advanced.perform(self.bench, dict(key="audio"), self.session))
        self.assertTrue(advanced.perform(self.bench, dict(key="audio", previous=0x18, value=0x1A), self.session))
        self.assertEqual(blob, bytes([0, 1, 0x1A]) + bytes(range(3, 26)))
        for raw in ("", "00", "00000120000201", "0000013b000100"):
            self.app.request = lambda *a, **k: {"ok": True, "reply": raw}
            with self.assertRaises(ValueError):
                advanced.perform(self.bench, dict(key="channel"), self.session)
        self.assertFalse(advanced.choices("iso_limit", 0x41))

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
        self.app.request = lambda *a, **k: {"ok": True, "reply": "00000120000102"}
        self.assertTrue(get("/api/advanced", b'{"key":"channel"}', **headers)["ok"])
        self.assertEqual(get("/cue/controls")["info"]["音声チャンネル（取得時）"], ["ステレオ"])
        with self.assertRaises(urllib.error.HTTPError):
            get("/api/media/delete", b"{}")
        self.begin()
        with self.assertRaises(urllib.error.HTTPError):
            get("/api/exposure/auto", b"{}", **headers)


class PanelTests(unittest.TestCase):
    def test_pairing_only_lasts_one_process(self):
        registry = SessionRegistry()
        self.assertFalse(hasattr(registry, "path"))
        camera = SimpleNamespace(address="SIMULATED", ssid="synthetic", password="example",
                                 advert={"model_id": 34}, name="Virtual")
        registry.remember(camera)
        registry.set_network(camera.address, "TEST", "session-only")
        self.assertEqual(registry.network_password("TEST"), "session-only")
        self.assertNotIn("password", registry.public()[0])
        other = SessionRegistry()
        self.assertFalse(other.public())
        self.assertIsNone(other.network_password("TEST"))

    def test_readback_requires_the_reported_pair(self):
        state = dict(settings=dict(resolution_code=16, fps_code=4, wb="manual", wb_kelvin=5600,
                                   iso_code=4), image=dict(color=0), capture_mode=1)
        self.assertTrue(matches(state, "iso/4", {}))
        self.assertFalse(matches(state, "iso/5", {}))
        self.assertTrue(matches(state, "wb", dict(mode="manual", kelvin=5600)))
        self.assertFalse(matches(state, "wb", dict(mode="manual", kelvin=5700)))
        self.assertTrue(matches(state, "video-format", dict(res=16, fps=4)))
        self.assertFalse(matches(state, "video-format", dict(res=16, fps=3)))
        self.assertTrue(matches(state, "image", dict(name="color", value=0)))
        self.assertFalse(matches({}, "iso/4", {}))
        self.assertIsNone(matches(state, "photo", {}))


if __name__ == "__main__":
    unittest.main()
