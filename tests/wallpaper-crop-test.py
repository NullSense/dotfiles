#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12,<3.13"
# dependencies = ["numpy", "pillow"]
# ///
"""wallpaper-crop: library bookkeeping (departed sources, embeddings store, served-saliency
decoding), the linear-light resampler, monitor detection, per-monitor outputs, neighbours,
cycle-mode selection and the accent colour. No model server or Hyprland needed."""
import sys
sys.dont_write_bytecode = True
import base64
import importlib.machinery
import importlib.util
import json
import tempfile
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
loader = importlib.machinery.SourceFileLoader("wallpaper_crop", str(ROOT / "home/.local/bin/wallpaper-crop"))
spec = importlib.util.spec_from_loader(loader.name, loader)
wc = importlib.util.module_from_spec(spec)
sys.modules[loader.name] = wc
loader.exec_module(wc)


def entry(source: str, path: str, stamp: str = "1:1"):
    return wc.Entry(path, "A", "T", "", 4, 3, json.dumps({}), source, stamp)


def test_replaced_extension_keeps_crop(tmp: Path) -> None:
    """Regression 2026-11-30: a scan replaced as Title.png (old Title.jpg moved away) shares
    crops/…/Title.jpg with the departed entry; dropping the old entry deleted the new crop,
    so every later build re-cropped the painting."""
    root = tmp / "originals"
    crop = tmp / "crops/A/Title.jpg"
    crop.parent.mkdir(parents=True)
    crop.write_bytes(b"jpg")
    thumbs = wc.stem_dir(tmp, ".thumbs", "crops/A/Title.jpg")
    thumbs.mkdir(parents=True)
    old, new = str(root / "A/Title.jpg"), str(root / "A/Title.png")
    index = {old: entry(old, "crops/A/Title.jpg"), new: entry(new, "crops/A/Title.jpg")}
    assert wc.drop_departed(tmp, index, {new}, [root]) == 1
    assert list(index) == [new]
    assert crop.exists() and thumbs.exists(), "live entry's crop/previews were deleted"
    # A source that left for good still takes its files with it.
    assert wc.drop_departed(tmp, index, set(), [root]) == 1
    assert not crop.exists() and not thumbs.exists()


def test_embeddings_store(tmp: Path) -> None:
    path = tmp / "embeddings.npz"
    store = wc.Embeddings(path)
    v = np.random.default_rng(0).normal(size=1024).astype(np.float32)
    v /= np.linalg.norm(v)
    store.put("/a", "1:1", v)
    store.put("/b", "2:2", -v)
    store.save()
    again = wc.Embeddings(path)
    assert np.allclose(again.get("/a", "1:1"), v, atol=1e-3)
    assert again.get("/a", "9:9") is None, "a changed stamp must re-embed"
    again.retain(["/b"])
    again.save()
    with np.load(path) as z:
        assert z["source"].tolist() == ["/b"] and z["vector"].dtype == np.float16
        assert z["vector"].shape == (1, 1024) and str(z["model"]) == wc.TAGGER_ID
    np.savez(path, source=np.array(["/b"]), stamp=np.array(["2:2"]),
             vector=np.zeros((1, 1024), np.float16), model=np.array("other@model"))
    assert wc.Embeddings(path).get("/b", "2:2") is None, "another model's vectors must not be reused"


def test_saliency_decodes_log_density() -> None:
    log = np.log(np.arange(1, 13, dtype=np.float32)).reshape(3, 4)

    class Stub:
        def post(self, path, body, base=""):
            assert path == wc.SALIENCY_PATH and base == wc.SWAP
            assert body["window_width_px"] == 4 and body["image"].startswith("data:image/png;base64,")
            return {"shape": [3, 4], "dtype": "float32",
                    "log_density": base64.b64encode(log.astype("<f4").tobytes()).decode()}

    from PIL import Image
    p = wc.Saliency(Stub()).density(Image.new("RGB", (4, 3)), 4)
    assert p.dtype == np.float64 and abs(p.sum() - 1) < 1e-12
    assert np.allclose(p, np.arange(1, 13).reshape(3, 4) / 78)


def test_linear_light_resample() -> None:
    """Flat colours survive the sRGB→linear→sRGB round trip; detail averages in LINEAR light
    (1-px black/white stripes halved → 50% linear = sRGB 188, not the gamma-space 128)."""
    from PIL import Image
    flat = Image.new("RGB", (300, 200), (200, 120, 37))
    out = np.asarray(wc.resample(flat, (0, 0, 300, 200), (90, 60))).astype(int)
    assert np.abs(out - [200, 120, 37]).max() <= 1
    stripes = np.zeros((64, 64, 3), np.uint8)
    stripes[:, ::2] = 255
    half = np.asarray(wc.resample(Image.fromarray(stripes), (0, 0, 64, 64), (32, 32)))
    assert abs(int(half[16, 8:24].mean()) - 188) <= 2, half[16, 8:24].mean()


def test_resample_strips_match_one_pass() -> None:
    """Strip processing (bounded memory on gigapixel scans) equals a single full-frame pass,
    for a box that is fractional and off-centre."""
    from PIL import Image
    rng = np.random.default_rng(1)
    src = Image.fromarray(rng.integers(0, 256, (400, 530, 3), dtype=np.uint8))
    box = (17.5, 33.25, 497.0, 303.0)
    one = np.asarray(wc.resample(src, box, (160, 90))).astype(int)
    saved = wc.STRIP_PIXELS
    try:
        wc.STRIP_PIXELS = 1  # forces the minimum strip (8 output rows)
        many = np.asarray(wc.resample(src, box, (160, 90))).astype(int)
    finally:
        wc.STRIP_PIXELS = saved
    assert np.abs(one - many).max() <= 1


def test_every_output_is_one_step_from_the_source(tmp: Path) -> None:
    """No chained resize: every rendered output is resampled straight from the source image,
    with the variant's window (or the whole painting for `full`) as the box."""
    from PIL import Image
    src = Image.new("RGB", (6000, 4000), (90, 60, 30))
    plan = {"smart": {"box": [0, 312, 6000, 3687], "kept": 0.9},
            "closer": {"box": [450, 500, 5550, 3369], "kept": 0.8},
            "full": {"box": [0, 0, 6000, 4000], "kept": 1.0}}
    e = wc.Entry("crops/A/T.jpg", "A", "T", "", 6000, 4000, json.dumps(plan), "/s/T.jpg", "1:1")
    calls = []
    real = wc.resample

    def spy(img, box, size):
        assert img is src, "resampled from something other than the source"
        calls.append((tuple(box), size))
        return real(img, box, size)
    wc.resample = spy
    try:
        outs = wc.wall_outputs(tmp, e, "smart", (3840, 2160), [(2560, 1440), (1440, 2560)]) \
            + wc.preview_outputs(tmp, e)
        wc.render_outputs(src, e, outs)
    finally:
        wc.resample = real
    # 3 wallpaper renders + 3 previews + the gallery parts (card main, tile)
    assert len(calls) == len(outs) == 3 + 3 + 2
    assert [o.path.name for o in outs][-2:] == ["main.jpg", "tile.jpg"] and outs[-1].size == wc.TILE
    for o in outs:
        assert Image.open(o.path).size == o.size, o
    assert calls[0] == ((0.0, 312.0, 6000.0, 3687.0), (3840, 2160))
    portrait = calls[2][0]  # 1440x2560 monitor: a centred 9:16 window of the smart box
    assert abs((portrait[2] - portrait[0]) / (portrait[3] - portrait[1]) - 1440 / 2560) < 1e-6
    assert calls[[o.variant for o in outs].index("full")][0] == (0.0, 0.0, 6000.0, 4000.0)


def test_small_sources_share_the_base_file(tmp: Path) -> None:
    """Never upscale: a window narrower than a monitor is shown at native resolution, so that
    monitor uses the base file instead of a duplicate render; wider ones get their own."""
    def entry(w):
        h = round(w * 9 / 16)
        plan = {"smart": {"box": [0, 0, w, h], "kept": 1.0}}
        return wc.Entry("crops/A/T.jpg", "A", "T", "", w, h, json.dumps(plan), "/s", "1:1")
    base, qhd = (3840, 2160), (2560, 1440)
    assert wc.screen_file(tmp, entry(2000), "smart", base, qhd) == tmp / "crops/A/T.jpg"
    assert wc.screen_file(tmp, entry(3000), "smart", base, qhd) == tmp / ".screens/2560x1440/crops/A/T.jpg"
    assert wc.screen_file(tmp, entry(3000), "smart", base, base) == tmp / "crops/A/T.jpg"
    assert [o.size for o in wc.wall_outputs(tmp, entry(2000), "smart", base, [base, qhd])] == [base]


def test_monitor_sizes_swap_for_rotation() -> None:
    mons = [{"name": "DP-1", "width": 3840, "height": 2160, "transform": 0},
            {"name": "DP-2", "width": 2560, "height": 1440, "transform": 1},
            {"name": "DP-3", "width": 1920, "height": 1080, "transform": 7},
            {"name": "DP-4", "width": 1920, "height": 1200, "transform": 2},
            {"name": "HDMI-A-1", "width": 1920, "height": 1080, "transform": 0, "disabled": True}]
    assert wc.monitor_sizes(mons) == [("DP-1", 3840, 2160), ("DP-2", 1440, 2560),
                                      ("DP-3", 1080, 1920), ("DP-4", 1920, 1200)]


def test_neighbours() -> None:
    v = np.array([[1, 0, 0], [0.9, 0.1, 0], [0, 1, 0], [0.5, 0.5, 0], [0, 0, 1]], np.float32)
    near = wc.neighbours(["a", "b", "c", "d", "e"], v, k=3)
    assert near["a"] == ["b", "d", "c"]
    assert all(s not in near[s] for s in near), "a painting is not its own neighbour"
    assert near["e"][:1] != ["e"] and len(near["e"]) == 3
    assert wc.neighbours(["only"], v[:1]) == {"only": []}


def test_time_of_day_pool() -> None:
    pool = [f"p{i}" for i in range(10)]
    moods = {f"p{i}": ["Night"] for i in range(7)} | {"p7": ["Sunrise"], "p8": ["Daylight"], "p9": []}
    assert wc.time_pool(pool, moods, 23) == {f"p{i}" for i in range(7)}
    assert wc.time_pool(pool, moods, 2) == {f"p{i}" for i in range(7)}, "night wraps past midnight"
    assert wc.time_pool(pool, moods, 7) is None, "too few morning paintings: whole pool"


def test_pick_next_bag_and_filters() -> None:
    import random
    rng = random.Random(0)
    pool = ["a", "b", "c", "d"]
    # plain bag: in order, never the current one, departed entries dropped
    pick, bag = wc.pick_next(["x", "a", "b"], pool, rng, current="a")
    assert (pick, bag) == ("b", ["a"])
    # time of day: skip bag items that don't fit the hour
    pick, bag = wc.pick_next(["a", "b", "c"], pool, rng, allowed={"c", "d"})
    assert (pick, bag) == ("c", ["a", "b"])
    # nothing fitting in the bag: a fitting repeat from the pool, bag untouched
    pick, bag = wc.pick_next(["a", "b"], pool, rng, allowed={"d"})
    assert (pick, bag) == ("d", ["a", "b"])
    # spread: skip close ones; if everything is close, relax spread before time of day
    pick, _ = wc.pick_next(["a", "b", "c"], pool, rng, too_close=lambda s: s in {"a", "b"})
    assert pick == "c"
    pick, _ = wc.pick_next(["a", "b"], pool, rng, allowed={"a", "b"}, too_close=lambda s: True)
    assert pick == "a"
    # empty bag refills with a shuffle of the whole pool
    pick, bag = wc.pick_next([], pool, rng)
    assert sorted([pick, *bag]) == pool


def test_spread_filter() -> None:
    v = {"a": np.array([1, 0], np.float16), "b": np.array([0.95, 0.3], np.float16),
         "c": np.array([0, 1], np.float16)}
    close = wc.spread_filter(v, ["a"], threshold=0.75)
    assert close("b") and not close("c") and not close("unknown")
    assert wc.spread_filter(v, []) is None


def test_accent_colour() -> None:
    bg = (29, 32, 33)
    # a big dull brown and a smaller vivid blue: the blue wins, made legible on the dark theme
    rgb = wc.pick_accent([((90, 70, 50), 0.7), ((30, 60, 160), 0.2), ((20, 20, 20), 0.1)], bg)
    assert rgb[2] > rgb[0] and wc.wcag_contrast(rgb, bg) >= 4.5
    grey = wc.pick_accent([((60, 60, 60), 1.0)], bg)  # nothing saturated: still legible
    assert wc.wcag_contrast(grey, bg) >= 4.5
    # Regression 2026-11-30: hl.config rejects hyprlang gradient strings ("rgba(…) 0deg");
    # the saved theme colours must round-trip as a Lua {colors=…, angle=…} table.
    one = wc.hypr_value("gradient data: ff83a598 0deg\nset: true\n")
    assert one == {"colors": ["rgba(83a598ff)"], "angle": 0}
    assert wc.lua_value(one) == '{colors={"rgba(83a598ff)"},angle=0}'
    two = wc.hypr_value("gradient data: ff112233 80445566 45deg")
    assert wc.lua_value(two) == '{colors={"rgba(112233ff)","rgba(44556680)"},angle=45}'
    assert wc.lua_value("rgb(e9c896)") == '"rgb(e9c896)"'
    assert wc.hypr_value("no such option") is None


def test_hyprlock_blocks_copy_the_look() -> None:
    conf = "general {\n}\nbackground {\n    monitor =\n    # note\n    color = $color\n" \
           "    path = ~/x\n    blur_passes = 3\n}\nlabel {\n    monitor =\n}\n"
    text = wc.hyprlock_backgrounds([("DP-1", 3840, 2160), ("DP-2", 2560, 1440)], conf)
    assert text.count("background {") == 2 and "monitor = DP-2" in text
    assert "current@DP-1.jpg" in text and "blur_passes = 3" in text and "color = $color" in text
    assert "# note" not in text and "~/x" not in text


def test_preferred_fit(tmp: Path) -> None:
    """A painting's fit: the variant last picked for it, else full for square-ish works,
    else smart; a remembered fit the painting no longer has falls back to the rule."""
    wc.FITS = tmp / "fits"
    plan = {"smart": {"box": [0, 0, 4, 2], "kept": 0.9}, "closer": {"box": [0, 0, 3, 2], "kept": 0.8},
            "full": {"box": [0, 0, 4, 3], "kept": 1.0}}
    wide = wc.Entry("crops/A/W.jpg", "A", "W", "", 4000, 2600, json.dumps(plan), "/s/W.jpg", "1:1")
    square = wc.Entry("crops/A/S.jpg", "A", "S", "", 4000, 3600, json.dumps(plan), "/s/S.jpg", "1:1")
    assert wc.preferred_fit(wide, {}) == "smart"
    assert wc.preferred_fit(square, {}) == "full"
    wc.remember_fit("/s/W.jpg", "closer")
    wc.remember_fit("/s/S.jpg", "closest")  # not in this plan
    fits = wc.read_fits()
    assert fits == {"/s/W.jpg": "closer", "/s/S.jpg": "closest"}
    assert wc.preferred_fit(wide, fits) == "closer"
    assert wc.preferred_fit(square, fits) == "full"


def test_collections(tmp: Path) -> None:
    """Collections: 2+ paintings per value, biggest first, members most typical first
    (closest to the members' mean embedding); "Unclassified"/"Undated" are not collections."""
    def e(src, artist, year, mood, mv="[]"):
        return wc.Entry(f"crops/{src}.jpg", artist, src, year, 4, 3, "{}", src, "1:1", movement=mv,
                        tags=json.dumps({"mood": mood}))
    index = {x.source: x for x in [
        e("a", "Cole", "1836", ["Storm"]), e("b", "Cole", "1840", ["Storm"]),
        e("c", "Cole", "", ["Storm"], '["Unclassified"]'), e("d", "Turner", "1812", ["Night"])]}
    store = wc.Embeddings(tmp / "e.npz")
    for s, v in {"a": [1, 0], "b": [1, 0.1], "c": [0, 1], "d": [1, 1]}.items():
        store.put(s, "1:1", np.array(v + [0] * 1022, dtype=np.float32) / np.linalg.norm(v))
    kinds = {k["key"]: k for k in wc.collections(index, store)}
    assert [c["value"] for c in kinds["artist"]["collections"]] == ["Cole"], "Turner has one painting"
    assert kinds["artist"]["collections"][0]["members"][-1] == "c", "least typical last"
    assert "movement" not in kinds, "Unclassified only"
    assert [c["value"] for c in kinds["era"]["collections"]] == ["1800–1849"]
    assert kinds["mood"]["collections"][0]["count"] == 3


def test_time_bands_cover_the_day() -> None:
    names = [wc.time_band(h)[0] for h in range(24)]
    assert names[4] == "night" and names[5] == "morning" and names[11] == "day" and names[20] == "evening"
    assert names[21] == "night" and names[0] == "night"


def main() -> int:
    tests = [v for k, v in list(globals().items()) if k.startswith("test_")]
    for t in tests:
        with tempfile.TemporaryDirectory() as d:
            args = [Path(d)] if t.__code__.co_argcount else []
            t(*args)
        print(f"ok  {t.__name__}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
