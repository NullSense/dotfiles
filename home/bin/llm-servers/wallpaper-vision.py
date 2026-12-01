#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12,<3.13"
# dependencies = [
#   "torch==2.9.1",
#   "torchvision==0.24.1",
#   "numpy==2.5.5",
#   "scipy==1.18.1",
#   "pillow==13.0.0",
#   "boltons==26.2.0",
#   "einops==0.8.2",
#   "ftfy==6.3.1",
#   "regex==2026.11.30",
#   "tqdm==4.70.1",
#   "transformers==4.57.6",
#   "deepgaze-pytorch @ git+https://github.com/matthias-k/DeepGaze@c7db17e2d1d7ea6468ffdee2cfaddf141095dcff",
#   "clip @ git+https://github.com/openai/CLIP@d05afc436d78f1c48dc0dbf8e5980a9d471f35f6",
#   "fastapi==0.128.0",
#   "uvicorn==0.40.0",
# ]
#
# [[tool.uv.index]]
# name = "pytorch-cu128"
# url = "https://download.pytorch.org/whl/cu128"
# explicit = true
#
# [tool.uv.sources]
# torch = { index = "pytorch-cu128" }
# torchvision = { index = "pytorch-cu128" }
# ///
"""wallpaper-vision — the wallpaper library's vision models behind one HTTP server.

Launched by llama-swap (entry `wallpaper-vision`, wrapper ~/bin/llm-servers/wallpaper-vision);
wallpaper-crop is its client. Each model loads on its first request, so a caller that only
embeds never pays for DeepGaze.

  POST /v1/embeddings   Mistral Multimodal Embed 1B ("Clipstral") @4d0e936, 1024-dim, L2-normalised.
      text:   {"input": "..." | ["...", ...]}            one vector per string, in order
      images: {"messages": [{"role": "user", "content": [{"type": "image_url",
                "image_url": {"url": "data:image/png;base64,..."}}]}]}
              the same chat shape the embeddinggemma-2 route takes; one vector per image part.
              An `input` string that is an image data URI is embedded as an image too (that
              form survives litellm's /v1/embeddings, which may not forward `messages`).
      Images are resized by the checkpoint's own processor (native aspect, long side 448);
      text is tokenized as one padded batch. `encoding_format: "base64"` returns
      little-endian float32 bytes like the OpenAI API.
  POST /v1/saliency     DeepGaze MSDB fixation log-density for an image, uniform centre bias.
      {"image": <data URI or base64 PNG>, "window_width_px": float, "screen_width_deg": 32,
       "precision": "tf32" (default) | "fp32" | "fp16" | "bf16"}
      → {"shape": [h, w], "dtype": "float32", "log_density": <base64 little-endian>}
      pixel_per_dva = window_width_px / screen_width_deg (MSDB rescales to fixed px/degree).
      The density is exp(log_density) normalised to sum 1 — done by the client in float64.
  POST /v1/rank         text → nearest stored vectors (text-to-image search with Clipstral).
      {"query": "...", "vectors": "/abs/path.npz", "top_k": 50, "template": "a painting of {}"}
      Optional "sources" restricts search to the supplied source IDs. Unknown IDs are ignored.
      The .npz holds `source` (N,) ids and `vector` (N, D) Clipstral embeddings (wallpaper-crop's
      embeddings.npz); it is loaded once and reloaded when its mtime changes.
      → {"model": ..., "results": [{"id": <source>, "score": <cosine>}, ...]} best first.
  GET  /health, /v1/models

Send images losslessly (PNG): the server analyses exactly the pixels it receives, so the
client keeps control of resizing and results match the old in-process code bit for bit
(apart from the bf16 similarity matmul, which now happens client-side in float32).
"""
from __future__ import annotations

import base64
import io
import os
import threading
import time

import numpy as np
from fastapi import FastAPI, HTTPException
from fastapi.responses import JSONResponse
from PIL import Image

Image.MAX_IMAGE_PIXELS = None

CLIPSTRAL_REPO = "mistralai/Mistral-Multimodal-Embed-1B"
CLIPSTRAL_REV = "4d0e936674cff0439f1727058fcf98fc15066090"
CLIPSTRAL_ID = f"{CLIPSTRAL_REPO}@{CLIPSTRAL_REV}"
SALIENCY_ID = "deepgaze-msdb@c7db17e2d1d7"
DEVICE = os.environ.get("WALLPAPER_VISION_DEVICE") or None  # cuda when available
# DeepGaze compute precision when the request names none. MEASURED 2026-11-30 on 16 paintings
# (crop boxes vs the in-process fp32 reference; server ms/image median, analysis image ≤1024 px):
#   fp32 identical, 332-390 ms · tf32 matmuls identical, 281 ms · fp16 autocast 4/16 differ (≤21 px),
#   280 ms · bf16 autocast 14/16 differ (≤280 px). TF32 is the only free speed-up; the others move crops.
SALIENCY_PRECISION = os.environ.get("WALLPAPER_VISION_SALIENCY_PRECISION", "tf32")

app = FastAPI(title="wallpaper-vision")


class Lazy:
    """A model loaded on first use; one lock serialises loading and inference."""

    def __init__(self, load) -> None:
        self._load, self._obj, self.lock = load, None, threading.Lock()

    @property
    def loaded(self) -> bool:
        return self._obj is not None

    def get(self):
        if self._obj is None:
            self._obj = self._load()
        return self._obj


def _device() -> str:
    import torch
    return DEVICE or ("cuda" if torch.cuda.is_available() else "cpu")


def _load_clipstral():
    import torch
    from transformers import AutoImageProcessor, AutoModel, AutoTokenizer
    dev = _device()
    dtype = torch.bfloat16 if dev == "cuda" else torch.float32
    kw = dict(revision=CLIPSTRAL_REV, trust_remote_code=True)
    model = AutoModel.from_pretrained(CLIPSTRAL_REPO, dtype=dtype, **kw).eval().to(dev)
    return dict(torch=torch, dev=dev, dtype=dtype, model=model,
                processor=AutoImageProcessor.from_pretrained(CLIPSTRAL_REPO, **kw),
                tok=AutoTokenizer.from_pretrained(CLIPSTRAL_REPO, **kw))


def _load_deepgaze():
    import torch
    import deepgaze_pytorch
    dev = _device()
    return dict(torch=torch, dev=dev, model=deepgaze_pytorch.DeepGazeMSDB(pretrained=True).to(dev).eval())


CLIPSTRAL, DEEPGAZE = Lazy(_load_clipstral), Lazy(_load_deepgaze)


def decode_image(ref: str) -> Image.Image:
    if not isinstance(ref, str) or not ref:
        raise HTTPException(400, "image must be a data URI or base64 string")
    if ref.startswith("data:"):
        ref = ref.split(",", 1)[-1]
    try:
        return Image.open(io.BytesIO(base64.b64decode(ref))).convert("RGB")
    except (ValueError, OSError) as exc:
        raise HTTPException(400, f"undecodable image: {exc}") from exc


def is_image_uri(s) -> bool:
    return isinstance(s, str) and s.startswith("data:image/")


# ── Clipstral ────────────────────────────────────────────────────────────────

def embed_texts(texts: list[str]) -> tuple[np.ndarray, int]:
    m = CLIPSTRAL.get()
    torch = m["torch"]
    t = m["tok"](texts, padding=True, return_tensors="pt")
    with torch.inference_mode():
        f = m["model"].get_text_features(t.input_ids.to(m["dev"]), t.attention_mask.to(m["dev"]))
    return f.float().cpu().numpy(), int(t.attention_mask.sum())


def embed_image(img: Image.Image) -> np.ndarray:
    m = CLIPSTRAL.get()
    torch = m["torch"]
    pv = [p.to(m["dev"], m["dtype"]) for p in m["processor"]([img])["pixel_values"]]
    with torch.inference_mode():
        f = m["model"].get_image_features(pv)
    return f.float().cpu().numpy()[0]


@app.post("/v1/embeddings")
def embeddings(body: dict):
    items: list[tuple[str, object]] = []  # ("text", str) | ("image", PIL)
    inp = body.get("input")
    if isinstance(inp, str):
        inp = [inp]
    for s in inp or []:
        if not isinstance(s, str):
            raise HTTPException(400, "input must be strings (token arrays are not supported)")
        items.append(("image", decode_image(s)) if is_image_uri(s) else ("text", s))
    for msg in body.get("messages") or []:
        content = msg.get("content")
        parts = [{"type": "text", "text": content}] if isinstance(content, str) else content or []
        for part in parts:
            if part.get("type") == "image_url":
                url = part["image_url"]["url"] if isinstance(part.get("image_url"), dict) else part.get("image_url")
                items.append(("image", decode_image(url)))
            elif part.get("type") == "text" and part.get("text"):
                items.append(("text", part["text"]))
    if not items:
        raise HTTPException(400, "nothing to embed: send `input` or `messages`")

    vecs: list[np.ndarray | None] = [None] * len(items)
    tokens = 0
    with CLIPSTRAL.lock:
        texts = [(i, s) for i, (k, s) in enumerate(items) if k == "text"]
        if texts:  # one padded batch, as the tagger always encoded its prompts
            arr, tokens = embed_texts([s for _, s in texts])
            for (i, _), v in zip(texts, arr):
                vecs[i] = v
        for i, (k, img) in enumerate(items):
            if k == "image":
                vecs[i] = embed_image(img)
    data = []
    for i, v in enumerate(vecs):
        v = v / np.linalg.norm(v)
        emb = base64.b64encode(v.astype("<f4").tobytes()).decode() \
            if body.get("encoding_format") == "base64" else v.tolist()
        data.append({"object": "embedding", "index": i, "embedding": emb})
    return {"object": "list", "data": data, "model": CLIPSTRAL_ID,
            "usage": {"prompt_tokens": tokens, "total_tokens": tokens}}


# ── retrieval ────────────────────────────────────────────────────────────────

_STORES: dict[str, tuple[int, list[str], np.ndarray, dict[str, int]]] = {}


def stored_vectors(path) -> tuple[list[str], np.ndarray, dict[str, int]]:
    """Source IDs, unit float32 vectors and source-to-row lookup, cached by mtime."""
    if not isinstance(path, str) or not path.endswith(".npz"):
        raise HTTPException(400, "vectors must be the path of an .npz file")
    p = os.path.realpath(os.path.expanduser(path))
    try:
        mtime = os.stat(p).st_mtime_ns
    except OSError as exc:
        raise HTTPException(400, f"vectors: {exc}") from exc
    hit = _STORES.get(p)
    if hit is None or hit[0] != mtime:
        with np.load(p) as z:
            ids, vec = z["source"].tolist(), z["vector"].astype(np.float32)
        vec /= np.maximum(np.linalg.norm(vec, axis=1, keepdims=True), 1e-12)
        rows = {source: row for row, source in enumerate(ids)}
        hit = _STORES[p] = (mtime, ids, vec, rows)
    return hit[1], hit[2], hit[3]


@app.post("/v1/rank")
def rank(body: dict):
    query = body.get("query")
    if not isinstance(query, str) or not query.strip():
        raise HTTPException(400, "query must be a non-empty string")
    template = body.get("template") or "{}"
    top_k = max(1, min(int(body.get("top_k", 50)), 1000))
    sources = body.get("sources")
    if "sources" in body and (
        not isinstance(sources, list) or not all(isinstance(source, str) for source in sources)
    ):
        raise HTTPException(400, "sources must be a list of source IDs")
    ids, vec, rows = stored_vectors(body.get("vectors"))
    if sources is not None:
        selected = sorted({rows[source] for source in sources if source in rows})
        ids = [ids[row] for row in selected]
        if len(selected) != len(vec):
            vec = vec[selected]
    if not ids:
        return {"model": CLIPSTRAL_ID, "results": []}
    with CLIPSTRAL.lock:
        q, _ = embed_texts([template.replace("{}", query.strip())])
    q = q[0] / np.linalg.norm(q[0])
    sims = vec @ q
    order = np.argsort(-sims)[:top_k]
    return {"model": CLIPSTRAL_ID, "results": [{"id": ids[i], "score": round(float(sims[i]), 4)} for i in order]}


# ── DeepGaze MSDB ────────────────────────────────────────────────────────────

@app.post("/v1/saliency")
def saliency(body: dict):
    img = decode_image(body.get("image"))
    try:
        ppd = float(body["window_width_px"]) / float(body.get("screen_width_deg", 32.0))
    except (KeyError, TypeError, ValueError) as exc:
        raise HTTPException(400, "window_width_px (number) is required") from exc
    precision = body.get("precision", SALIENCY_PRECISION)
    if precision not in ("fp32", "tf32", "bf16", "fp16"):
        raise HTTPException(400, "precision must be fp32, tf32, bf16 or fp16")
    arr = np.asarray(img, dtype=np.float32)
    h, w = arr.shape[:2]
    centerbias = np.full((h, w), -np.log(h * w), dtype=np.float32)  # uniform
    with DEEPGAZE.lock:
        m = DEEPGAZE.get()
        torch = m["torch"]
        image_t = torch.from_numpy(arr.transpose(2, 0, 1)).unsqueeze(0).to(m["dev"])
        cb_t = torch.from_numpy(centerbias).unsqueeze(0).to(m["dev"])
        t0 = time.perf_counter()
        half = {"bf16": torch.bfloat16, "fp16": torch.float16}.get(precision)
        torch.backends.cuda.matmul.allow_tf32 = precision == "tf32"
        with torch.inference_mode(), torch.autocast("cuda", dtype=half or torch.float32,
                                                    enabled=half is not None and m["dev"] == "cuda"):
            log_density = m["model"](image_t, cb_t, pixel_per_dva=ppd, dataset=None)
        out = log_density.squeeze().float().cpu().numpy()
        elapsed = time.perf_counter() - t0
        del image_t, cb_t, log_density
        if m["dev"] == "cuda":
            torch.cuda.empty_cache()  # activations are transient; idle VRAM = weights only
    if body.get("dtype") == "float16":
        enc, dtype = out.astype("<f2"), "float16"
    else:
        enc, dtype = out.astype("<f4"), "float32"
    return {"model": SALIENCY_ID, "shape": [h, w], "dtype": dtype, "precision": precision,
            "elapsed_ms": round(elapsed * 1000, 1),
            "log_density": base64.b64encode(enc.tobytes()).decode()}


# ── housekeeping ─────────────────────────────────────────────────────────────

@app.get("/health")
def health():
    return {"status": "ok", "loaded": [n for n, m in
            (("clipstral", CLIPSTRAL), ("deepgaze", DEEPGAZE)) if m.loaded]}


@app.get("/v1/models")
def models():
    return {"object": "list", "data": [{"id": i, "object": "model", "owned_by": "wallpaper-vision"}
                                       for i in (CLIPSTRAL_ID, SALIENCY_ID)]}


@app.exception_handler(HTTPException)
def http_error(_, exc: HTTPException):  # OpenAI-shaped errors, like the other backends
    return JSONResponse({"error": {"message": exc.detail, "type": "invalid_request_error"}},
                        status_code=exc.status_code)


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host=os.environ.get("HOST", "127.0.0.1"), port=int(os.environ.get("PORT", "8019")),
                log_level="warning")
