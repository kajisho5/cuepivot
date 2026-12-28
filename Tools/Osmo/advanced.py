"""Explicit Pocket 4P reads and typed writes. Wire references in docs/DEVICES.md."""
import time

from camlink import camera as cam
from camlink.protocol import ADDR_GIMBAL

# Only these parameters are writable. The camera must return a known current value first.
PARAMS = {
    "iso_limit": (0x0F, "Auto ISO 上限", {i: str(100 << (i-1)) for i in range(2, 10)}),
    "channel": (0x20, "音声チャンネル", {1: "モノラル", 2: "ステレオ", 3: "空間オーディオ"}),
    "vocal": (0x4C, "ボーカル強調", {0: "オフ", 1: "オン"}),
    "focus_track": (0x3B, "AF-C", {0: "標準", 1: "商品展示", 2: "被写体ロック", 3: "登録被写体優先"}),
    "glamour": (0x39, "美顔効果", {0: "オフ", 1: "オン"}),
    "audio": (None, "風切音低減・指向性", {0x18: "低減オフ", 0x1A: "低減オン", 0xDA: "全方向",
                                      0x3A: "前方", 0xBA: "前後"}),
    "tracking": (None, "被写体追尾", {0: "オフ", 1: "追尾中"}),
}


def choices(key, color):
    values = PARAMS[key][2]
    if key == "iso_limit":
        if color in (None, 0x41):
            return {}
        if color == 0x17:
            return {k: v for k, v in values.items() if 4 <= k <= 7}
    return values


def context(state):
    return state["capture_mode"], (state["image"] or {}).get("color")


def extend(item, info, state, bench):
    mode, color = context(state)
    for key, (_, title, _) in PARAMS.items():
        allowed = choices(key, color)
        if not allowed:
            continue
        group = title + "（試験）"
        item(group, "現在値を取得", "advanced", key=key)
        last = bench.extra.get(key)
        if not last or last[0] != (mode, color):
            continue
        current = last[1]
        info[title + "（取得時）"] = allowed[current]
        for value, label in allowed.items():
            if value == current or (key in ("glamour", "tracking") and value != 0):
                continue
            item(group, label, "advanced", key=key, value=value, previous=current)
    item("ジンバル", "速度とチルトロックを取得", "advanced", key="gimbal")
    if "gimbal" in bench.extra:
        info["ジンバル（取得時）"] = bench.extra["gimbal"]
    for value, label in [(1, "シングル"), (2, "連続")]:
        item("フォーカス（試験・送信のみ）", label, "advanced", key="focus", value=value)


def read_param(call, key):
    pid = PARAMS[key][0]
    if key == "audio":
        data = call(0xA0)
        if len(data) == 27:
            return data[3], data[1:]
    elif key == "tracking":
        data = call(0xA5, b"\0")
        if len(data) == 4 and data[2:] == bytes(2):
            return data[1], b""
    else:
        request = cam.parameter_tlv_get(pid)
        reply = call(0x8E, request)
        length = {"glamour": 62, "focus_track": 2}.get(key, 1)
        if len(reply) == 6 + length and reply[:6] == b"\0" + request + bytes([length]):
            blob = reply[6:]
            if key == "glamour":
                return blob[5], blob
            if key != "focus_track" or blob[0] == 1:
                return blob[-1], blob
    raise ValueError("unexpected reply")


def perform(bench, data, session):
    app = bench.app
    state = app.state.snapshot()
    key = data["key"]
    value = data.get("value")
    ctx = context(state)

    def check():
        snap = app.state.snapshot()
        if (session != bench.status()["session"] or app.pocket_model() != 0x22
                or app.link != "on" or not snap["fresh"] or not snap["connected"]
                or snap["playback"] or snap["media_mode"] or context(snap) != ctx):
            raise ValueError("camera state changed")

    def call(cmd, payload=b"", gimbal=False):
        check()
        result = app.request(4 if gimbal else 2, cmd, payload, timeout=.9, quiet=True,
                             receiver=ADDR_GIMBAL if gimbal else None)
        reply = bytes.fromhex(result.get("reply", ""))
        check()
        if not result["ok"] or reply[:1] != b"\0":
            raise ValueError("missing camera confirmation")
        return reply

    check()
    if value is not None and type(value) is not int:
        return False
    if key == "focus":
        return value in (1, 2) and call(0x24, bytes([value])) == b"\0"
    if key == "gimbal":
        bench.extra.pop(key, None)
        reply = call(0x50, b"\x01\x04\x05", True)
        if (len(reply) != 8 or reply[:4] != b"\0\x01\x04\x01" or reply[5:7] != b"\x05\x01"
                or reply[4] > 1 or reply[7] > 2):
            return False
        bench.extra[key] = {"チルトロック": ["オフ", "オン"][reply[4]], "速度": ["速", "標準", "遅"][reply[7]]}
        return True
    allowed = choices(key, ctx[1])
    if not allowed:
        return False
    old = bench.extra.pop(key, None)
    current, blob = read_param(call, key)
    if current not in allowed:
        return False
    if value is not None:
        if (old != (ctx, current) or data["previous"] != current or value not in allowed
                or value == current or (key in ("glamour", "tracking") and value != 0)):
            return False
        if key == "tracking":
            call(0xA6, bytes(21))
        elif key == "audio":
            call(0x9F, blob[:2] + bytes([value]) + blob[3:])
        else:
            payload = bytes([value])
            if key == "glamour":
                payload = blob[:5] + b"\0" + blob[6:]
            if key == "focus_track":
                payload = b"\x01" + payload
                app.video_grace = time.monotonic() + 4
            pid = PARAMS[key][0]
            call(0x8E, bytes([1, 1, pid, 0, len(payload)]) + payload)
        current, _ = read_param(call, key)
        if current != value:
            return False
    bench.extra[key] = (ctx, current)
    return True
