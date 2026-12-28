"""One-shot bench moves. No discovery, network credentials or persistent presets.

Wire references and restrictions: docs/DEVICES.md. Not qualified for production.
"""
from dataclasses import dataclass
import secrets
import struct
import threading
import time

from camlink import camera as cam
from camlink.protocol import ADDR_GIMBAL


@dataclass(frozen=True)
class Frame:
    yaw: int
    pitch: int        # Native angle, NOT the displayed tilt.
    tilt: int
    lens: int

    def display(self):
        return f"{self.yaw / 10:+.1f}°  {self.tilt / 10:+.1f}°  {self.lens / cam.ZOOM_UNIT:.2f}×"

    def command(self):
        return struct.pack("<hhhBB", self.yaw, 0, self.pitch, 5, 20)


class Bench:
    """All session/command transitions are serialized by the same lock."""
    def __init__(self, app, enabled=False, clock=time.monotonic):
        self.app, self.enabled, self.clock = app, enabled, clock
        self.lock = threading.RLock()
        self.commands = threading.Lock()
        self.link = None
        self.target = None
        self.reset()

    def reset(self):
        self.session = secrets.token_hex(16)
        self.slots = {}
        self.extra = {}
        self.angles = self.lens = None
        self.angle_time = self.lens_time = 0
        self.lease = None
        self.retired = set()
        self.deadline = 0
        self.moving = None
        self.note = "連動オフ"

    def sync(self):
        link = self.app.datalink
        if self.link is not link or self.target != self.app.target:
            self.cancel()
            self.link, self.target = link, self.app.target
            self.reset()

    def report(self, link, message):
        with self.lock:
            self.sync()
            if self.link is not link or not link:
                return
            # A late report must not hide a gap that elapsed before the watchdog ran.
            if self.lease and self.clock() - self.angle_time > .30:
                self.cancel()
            data = message.payload
            if message.command == (4, 5):
                self.angles = None
                # Only full reports expose the Follow family. Reject FPV and unknown layouts.
                if len(data) == 50 and data[6] >> 6 == 2:
                    pitch, yaw, down = struct.unpack_from("<h2xh14xh", data)
                    if -480 <= yaw <= 1800 and -440 <= -down <= 700 and abs(pitch) <= 1800:
                        self.angles = yaw, pitch, -down
                        self.angle_time = self.clock()
            elif message.command == (0, 0x99):
                topic = cam.parse_topic(data)
                if topic and topic[0] == "cam_lens_state":
                    raw = topic[1]
                    lens = int.from_bytes(raw[14:16], "little")
                    self.lens = lens if len(raw) >= 16 and cam.ZOOM_UNIT <= lens <= 12 * cam.ZOOM_UNIT else None
                    self.lens_time = self.clock()

    def unavailable(self):
        app = self.app
        if not (self.link and app.link == "on" and self.link.ready.is_set() and not self.link.stopped.is_set()):
            return "カメラ未接続"
        if app.pocket_model() != 0x22:
            return "画角登録は Pocket 4P 専用です。"
        status = app.state.snapshot()
        if not status["connected"] or not status["fresh"]:
            return "本体の状態更新を待っています。"
        if status["playback"] or status["media_mode"] or status["capture_mode"] != cam.MODE_VIDEO:
            return "再生を終了し、通常動画モードにしてください。"
        color = (status["image"] or {}).get("color")
        if color is None:
            return "カラーモードを確認できません。"
        if color == 0x41:
            return "D-Log2 では画角登録と連動を使えません。"
        if not self.angles or self.clock() - self.angle_time > .30:
            return "姿勢報告がありません。Follow 設定を確認してください。"
        if not self.lens or self.clock() - self.lens_time > 5:
            return "新しい倍率報告を待っています。"
        return None

    def frame(self):
        if self.unavailable():
            return None
        return Frame(*self.angles, self.lens)

    def retire(self):
        if self.lease:
            self.retired.add(self.lease)
        self.lease = None

    def cancel(self):
        with self.lock:
            self.retire()
            if self.moving:
                self.moving = None
                self.note = "停止未確認"
                if self.link and not self.link.stopped.is_set():
                    for args in [(4, 0x14, struct.pack("<hhhBB", 0, 0, 0, 4, 1), ADDR_GIMBAL, 0),
                                 (2, 0xB8, cam.ZOOM_STOP)]:
                        try:
                            self.link.send(*args)
                        except OSError:
                            pass
            elif self.note == "受付可能":
                self.note = "連動オフ"

    def check(self):
        with self.lock:
            self.sync()
            if not self.lease:
                return
            now, current = self.clock(), self.frame()
            if not current or now >= self.deadline:
                self.cancel()
                return
            if not self.moving:
                return
            if now >= self.started + 5:
                self.cancel()
                self.note = "到達未確認・停止未確認"
                return
            # Never infer arrival from command acceptance or the pre-move lens cache.
            target = self.moving
            if (self.lens_time <= self.started or self.angle_time <= self.started
                    or now - self.lens_time > .5 or abs(current.pitch - target.pitch) > 2
                    or abs(current.lens - target.lens) > 3 or abs(current.yaw - target.yaw) > 2
                    or abs(current.tilt - target.tilt) > 2):
                self.stable = None
            elif self.stable is None:
                self.stable = self.angle_time
            elif self.angle_time - self.stable >= .4:
                self.moving = None
                self.retire()
                self.note = "目標値を観測・構図を確認"

    def status(self):
        with self.lock:
            self.check()
            reason = self.unavailable()
            current = None if reason else Frame(*self.angles, self.lens)
            return dict(reason=reason, session=self.session, enabled=self.enabled, armed=self.lease is not None,
                        moving=self.moving is not None, note=self.note,
                        position=current.display() if current else None,
                        slots={str(n): frame.display() for n, frame in self.slots.items()})

    def handle(self, body):
        with self.lock:
            self.check()
            action = body.get("action")
            if body.get("session") != self.session:
                return False
            if action == "stop":
                token = body.get("lease")
                if not isinstance(token, str) or not token or len(token) > 64:
                    return False
                # A stop can overtake its arm on separate HTTP connections.
                self.retired.add(token)
                if token != self.lease:
                    return False
                self.cancel()
                return True
            current = self.frame()
            n = body.get("number")
            if current is None:
                return False
            if action in ("capture", "arm") and self.commands.locked():
                return False
            if action == "capture" and n in (1, 2) and not self.lease:
                self.slots[n] = current
                self.note = f"画角 {n:02} を登録"
                return True
            if not self.enabled or not isinstance(body.get("lease"), str) or not body["lease"]:
                return False
            now = self.clock()
            if len(body["lease"]) > 64 or body["lease"] in self.retired:
                return False
            if action == "arm" and not self.lease and self.slots:
                self.lease = body["lease"]
                self.deadline = now + .8
                self.note = "受付可能"
                return True
            if self.lease != body["lease"]:
                return False
            if action == "pulse":
                self.deadline = now + .8
                return True
            if action != "recall" or self.moving or n not in self.slots:
                return False
            target = self.slots[n]
            # Small, local trial moves only. Reject wrap crossings and large sweeps.
            if (abs(target.yaw - current.yaw) > 300 or abs(target.pitch - current.pitch) > 200
                    or abs(target.tilt - current.tilt) > 200 or target.lens > 3 * cam.ZOOM_UNIT):
                self.cancel()
                self.note = "試験範囲外"
                return False
            self.started, self.stable, self.moving = now, None, target
            self.note = "移動中"
            try:
                self.link.send(4, 0x14, target.command(), ADDR_GIMBAL, 0)
                if (self.app.datalink is not self.link or self.app.target != self.target
                        or self.link.stopped.is_set() or self.clock() >= self.deadline):
                    self.cancel()
                    return False
                self.link.send(2, 0xB8, cam.zoom_payload(target.lens / cam.ZOOM_UNIT))
            except OSError:
                self.cancel()
                return False
            return True
