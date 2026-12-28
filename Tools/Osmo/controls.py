"""Build native menu choices from Osmo Client's mode-specific API."""
import json

import advanced
from camlink.models import MODELS, UNSUPPORTED_MODELS
from client.server import exposure_options
from camlink import camera as cam


def model_id(app):
    model = (app.registry.get(app.target) or {}).get("model_id")
    return model if model in MODELS and model not in UNSUPPORTED_MODELS else None


def matches(state, path, body):
    """Compare against the observed value, never the response code of a write."""
    settings = state.get("settings") or {}
    action, _, arg = path.partition("/")
    if action in ("mode", "exposure", "iso", "shutter", "ev"):
        actual = {"mode": state.get("capture_mode"), "exposure": settings.get("mode"),
                  "iso": settings.get("iso_code"), "shutter": settings.get("shutter_raw"),
                  "ev": (state.get("exposure") or {}).get("ev")}[action]
        return actual is not None and str(actual) == arg
    if action == "wb":
        return (settings.get("wb") == body["mode"] and
                (body["mode"] == "auto" or settings.get("wb_kelvin") == body["kelvin"]))
    if action == "video-format":
        return settings.get("resolution_code") == body["res"] and settings.get("fps_code") == body["fps"]
    if action == "photo-format":
        return settings.get("photo_size_code") == body["size"] and settings.get("photo_ratio_code") == body["ratio"]
    if action == "image":
        source = settings if body["name"] in ("fov", "eis") else (state.get("image") or {})
        return source.get(body["name"]) == body["value"]
    if action == "lapse":
        return all((state.get("lapse") or {}).get(key) == value for key, value in body.items())
    if action == "zoom":
        return (state.get("pocket") or {}).get("zoom") == body["factor"]
    if action == "record":
        return (state.get("record") or {}).get("state") == ("recording" if arg == "start" else "idle")
    return None


def controls(app):
    state = app.status()
    options = exposure_options(app)
    _, reported = app.state.capabilities()
    groups = {}
    candidates = {"撮影モード": "base", "ISO": "iso", "シャッター速度": "shutter",
                  "ホワイトバランス": "wb", "動画形式": "video_format", "スロー": "video_format",
                  "写真形式": "photo_size", "カラー": "color_mode"}

    def item(group, label, path, **body):
        if group in candidates and not reported.get("camcap_" + candidates[group]):
            group += "（参考）"
        groups.setdefault(group, []).append(dict(label=str(label), path=path, body=json.dumps(body),
                                                 selected=matches(state, path, body)))

    def choice(name, key, title, field, endpoint):
        for option in options[key]:
            item(name, option[title], endpoint + str(option[field]))

    model = model_id(app)
    active = (state["connected"] and state["fresh"] and app.link == "on" and model
              and not state["playback"] and not state["media_mode"])
    if active:
        supported = {entry["code"] for entry in cam.multiview_modes(model)}
        for code in options["capture_modes"] if options["capture_modes"] is not None else options["mode_names"]:
            if code not in supported:
                continue
            item("撮影モード", options["mode_names"].get(code, code), f"mode/{code}")
        for mode in options["modes"]:
            item("露出", mode, "exposure/" + mode)
        choice("ISO", "iso", "value", "code", "iso/")
        choice("シャッター速度", "shutter", "label", "raw", "shutter/")
        choice("露出補正", "ev", "label", "thirds", "ev/")
        item("ホワイトバランス", "自動", "wb", mode="auto")
        for k in options["wb_kelvin"]:
            item("ホワイトバランス", f"{k} K", "wb", mode="manual", kelvin=k)
        for res, rates in options["formats"]:
            for rate in rates:
                label = f"{options['resolutions'][res]} · {cam.FRAME_RATES.get(rate, rate)} fps"
                item("動画形式", label, "video-format", res=res, fps=rate)
        for opt in options["slowmo"]:
            item("スロー", opt["label"], "video-format", res=opt["res"], fps=opt["fps"])
        for opt in options["photo_formats"]:
            item("写真形式", opt["label"], "photo-format", size=opt["size"], ratio=opt["ratio"])
        for group, name, key in [("カラー", "color", "color_modes"), ("画角", "fov", "fov"),
                                  ("手ブレ補正", "eis", "eis"), ("シャープネス", "sharpness", "sharpness"),
                                  ("ノイズ低減", "denoise", "denoise")]:
            for opt in options[key]:
                value = opt["code"] if isinstance(opt, dict) else opt
                label = opt["label"] if isinstance(opt, dict) else opt
                item(group, label, "image", name=name, value=value)
        for group, key, field, param in [("撮影間隔", "intervals", "tenths", "interval"),
                                         ("撮影時間", "durations", "seconds", "duration"),
                                         ("ハイパーラプス", "hyperlapse", "ratio", "ratio")]:
            for opt in options[key]:
                item(group, opt["label"], "lapse", **{param: opt[field]})
        if app.pocket_model():
            for mode in cam.GIMBAL_MODES:
                item("ジンバル", mode, "gimbal", action="mode", value=mode)
            for speed in cam.GIMBAL_SPEEDS:
                item("ジンバル速度", speed, "gimbal", action="speed", value=speed)
            for action in ("recenter", "flip"):
                item("ジンバル", action, "gimbal", action=action)
            if (state["image"] or {}).get("color") != 0x41:
                for zoom in state["pocket"]["zoom_stops"]:
                    item("ズーム", f"{zoom}×", "zoom", factor=zoom)
        item("撮影", "録画開始", "record/start")
        item("撮影", "録画停止", "record/stop")
        item("撮影", "写真を撮影", "photo")

    # No BLE address, home network, local paths or camera name in the native panel.
    keys = ["connected", "fresh", "link", "stage", "capture_mode", "capture_mode_name",
            "record", "battery", "storage", "stores", "exposure", "settings", "image",
            "lapse", "pocket", "video_age", "playback", "media_mode", "topics", "multiview",
            "media_state", "downloads_active", "recovery"]
    info = {k: state.get(k) for k in keys}
    if model:
        info["機種"] = MODELS[model]
    if active and model == 0x22:
        advanced.extend(item, info, state, app.bench)
    known = app.registry.get(app.target) if app.target else None
    if known:
        info["接続設定"] = "共有 Wi-Fi" if known.get("network") else "カメラ Wi-Fi"
    info["reported_capabilities"] = sorted(reported)
    def lines(v):
        if isinstance(v, dict):
            return [f"{key}   {value}" for key, value in v.items() if value is not None]
        if isinstance(v, list):
            return [str(value) for value in v]
        return [str(v)]
    return dict(groups=groups, info={k: lines(v) for k, v in info.items() if v is not None},
                source=options["source"], session=app.bench.status()["session"])
