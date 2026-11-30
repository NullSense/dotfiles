#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12,<3.13"
# dependencies = ["numpy", "pillow"]
# ///
"""wallpaper-crop library bookkeeping: departed sources, the embeddings store and the
served-saliency decoding. No model server needed (Vision.post is stubbed)."""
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


def main() -> int:
    tests = [test_replaced_extension_keeps_crop, test_embeddings_store, test_saliency_decodes_log_density]
    for t in tests:
        with tempfile.TemporaryDirectory() as d:
            args = [Path(d)] if t.__code__.co_argcount else []
            t(*args)
        print(f"ok  {t.__name__}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
