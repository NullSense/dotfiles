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

Launched by llama-swap (entry `wallpaper-vision`, wrapper ~/bin/llm-servers/wallpaper-vision).
Wallpaper-crop is its client. Text embeddings use the checkpoint's text tower served by the
wallpaper-clipstral-vllm service. The text fallback, image tower and DeepGaze load lazily.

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
  POST /tokenize        Pinned text token IDs or pure-image vision patch count.
  /sift                 Bounded Clipstral serving surface: /tokenize, /v1/models, /v1/embeddings.
                        Text embeddings refuse inputs over the 1024-position serving bound.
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
import http.client
import io
import json
import os
import shutil
import sys
import tempfile
import threading
import time
from functools import partial
from pathlib import Path

import numpy as np
from fastapi import FastAPI, HTTPException
from fastapi.responses import JSONResponse
from PIL import Image

Image.MAX_IMAGE_PIXELS = None

CLIPSTRAL_REPO = "mistralai/Mistral-Multimodal-Embed-1B"
CLIPSTRAL_REV = "4d0e936674cff0439f1727058fcf98fc15066090"
CLIPSTRAL_ID = f"{CLIPSTRAL_REPO}@{CLIPSTRAL_REV}"
CLIPSTRAL_DIM = 1024
CLIPSTRAL_TEXT_PORT = 19619
CLIPSTRAL_TEXT_MAX_TOKENS = 1024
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


def _load_clipstral(tower: str):
    import torch
    from transformers import AutoModel, AutoTokenizer

    dev = _device()
    dtype = torch.bfloat16 if dev == "cuda" else torch.float32
    kw = {"revision": CLIPSTRAL_REV, "trust_remote_code": True}
    model = AutoModel.from_pretrained(CLIPSTRAL_REPO, dtype=dtype, **kw).eval()
    del model.temporal_encoder
    result = {"torch": torch, "dev": dev, "dtype": dtype, "model": model}
    if tower == "image":
        del model.text_model
    else:
        del model.vision_model
        result["tok"] = AutoTokenizer.from_pretrained(CLIPSTRAL_REPO, **kw)
    model.to(dev)
    return result


def _load_clipstral_tokenizer():
    from huggingface_hub import hf_hub_download
    from tokenizers import Tokenizer

    tokenizer_path = hf_hub_download(CLIPSTRAL_REPO, "tokenizer.json", revision=CLIPSTRAL_REV, local_files_only=True)
    return Tokenizer.from_file(tokenizer_path)


def _load_clipstral_processor():
    from transformers import AutoConfig, AutoImageProcessor

    options = {"revision": CLIPSTRAL_REV, "trust_remote_code": True}
    config = AutoConfig.from_pretrained(CLIPSTRAL_REPO, **options)
    return AutoImageProcessor.from_pretrained(CLIPSTRAL_REPO, **options), config.patch_size


def _load_deepgaze():
    import deepgaze_pytorch
    import torch

    dev = _device()
    return {"torch": torch, "dev": dev, "model": deepgaze_pytorch.DeepGazeMSDB(pretrained=True).to(dev).eval()}


CLIPSTRAL_TEXT_FALLBACK = Lazy(partial(_load_clipstral, "text"))
CLIPSTRAL_IMAGE = Lazy(partial(_load_clipstral, "image"))
CLIPSTRAL_TOKENIZER = Lazy(_load_clipstral_tokenizer)
CLIPSTRAL_PROCESSOR = Lazy(_load_clipstral_processor)
DEEPGAZE = Lazy(_load_deepgaze)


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

def _native_embed_texts(texts: list[str]) -> tuple[np.ndarray, int]:
    with CLIPSTRAL_TEXT_FALLBACK.lock:
        m = CLIPSTRAL_TEXT_FALLBACK.get()
        t = m["tok"](texts, padding=True, return_tensors="pt")
        with m["torch"].inference_mode():
            f = m["model"].get_text_features(t.input_ids.to(m["dev"]), t.attention_mask.to(m["dev"]))
        return f.float().cpu().numpy(), int(t.attention_mask.sum())


def _image_input(img: Image.Image):
    with CLIPSTRAL_PROCESSOR.lock:
        processor, patch_size = CLIPSTRAL_PROCESSOR.get()
        pixels, = processor([img])["pixel_values"]
    height, width = pixels.shape[-2:]
    return pixels, (height // patch_size) * (width // patch_size)


def embed_image(img: Image.Image) -> tuple[np.ndarray, int]:
    pixels, count = _image_input(img)
    with CLIPSTRAL_IMAGE.lock:
        m = CLIPSTRAL_IMAGE.get()
        with m["torch"].inference_mode():
            f = m["model"].get_image_features([pixels.to(m["dev"], m["dtype"])])
        return f.float().cpu().numpy()[0], count


def _text_sequences(texts: list[str], add_special_tokens: bool = True) -> list[list[int]]:
    with CLIPSTRAL_TOKENIZER.lock:
        encoded = CLIPSTRAL_TOKENIZER.get().encode_batch(texts, add_special_tokens=add_special_tokens)
    return [sequence.ids for sequence in encoded]


def _vllm_text_embeddings(texts: list[str], *, bounded: bool = False) -> tuple[np.ndarray, int] | None:
    """Pool the pinned text tower's first EOS on the local vLLM server."""
    sequences = _text_sequences(texts)
    if bounded and any(len(ids) > CLIPSTRAL_TEXT_MAX_TOKENS for ids in sequences):
        raise HTTPException(400, f"text exceeds the {CLIPSTRAL_TEXT_MAX_TOKENS}-token serving limit")
    tokens = [ids[:ids.index(2) + 1] for ids in sequences]  # Match first-EOS pooling.
    if bounded and tokens != sequences:
        # The native tower consumes the full input and pools at its first EOS.
        return None
    if any(len(ids) > CLIPSTRAL_TEXT_MAX_TOKENS for ids in tokens):
        return None

    connection = http.client.HTTPConnection("127.0.0.1", CLIPSTRAL_TEXT_PORT, timeout=1.0)
    try:
        connection.request(
            "POST", "/v1/embeddings",
            body=json.dumps({"model": CLIPSTRAL_ID, "input": tokens, "encoding_format": "base64"}),
            headers={"Content-Type": "application/json"},
        )
        response = connection.getresponse()
        if response.status != 200:
            return None
        data = json.load(response)
        if data.get("model") != CLIPSTRAL_ID:
            return None
        rows = sorted(data["data"], key=lambda row: row["index"])
        if [row["index"] for row in rows] != list(range(len(texts))):
            return None
        vectors = np.stack([
            np.frombuffer(base64.b64decode(row["embedding"], validate=True), dtype="<f4") for row in rows
        ])
        norms = np.linalg.norm(vectors, axis=1)
        if vectors.shape == (len(texts), CLIPSTRAL_DIM) and np.all((0.99 < norms) & (norms < 1.01)):
            return vectors, sum(map(len, sequences))
    except (OSError, http.client.HTTPException, ValueError, TypeError, KeyError, IndexError, AttributeError):
        return None
    finally:
        connection.close()
    return None


def embed_texts(texts: list[str], *, bounded: bool = False) -> tuple[np.ndarray, int]:
    result = _vllm_text_embeddings(texts, bounded=bounded)
    return _native_embed_texts(texts) if result is None else result


def _check_clipstral_model(body: dict):
    if "model" in body and body["model"] not in (CLIPSTRAL_ID, CLIPSTRAL_REPO, "clipstral"):
        raise HTTPException(400, "unknown Clipstral model")


def _pure_image(messages):
    match messages:
        case [{"role": "user", "content": [{"type": "image_url", "image_url": {"url": str(url)}}]}] if is_image_uri(url):
            return decode_image(url)
    raise HTTPException(400, "expected one user image data URI per conversation")


@app.post("/tokenize")
@app.post("/sift/tokenize")
def tokenize(body: dict):
    _check_clipstral_model(body)
    special = body.get("add_special_tokens", False)
    if not isinstance(special, bool):
        raise HTTPException(400, "add_special_tokens must be boolean")
    answer = {"model": CLIPSTRAL_ID, "max_model_len": CLIPSTRAL_TEXT_MAX_TOKENS}
    if isinstance(body.get("prompt"), str) and "messages" not in body:
        ids, = _text_sequences([body["prompt"]], special)
        return {**answer, "count": len(ids), "tokens": ids}
    if ("messages" in body and "prompt" not in body and not special
            and body.get("add_generation_prompt", False) is False):
        _, count = _image_input(_pure_image(body["messages"]))
        return {**answer, "count": count}
    raise HTTPException(400, "expected a text prompt or a single unframed user image")


@app.post("/v1/embeddings")
def embeddings(body: dict):
    return _embeddings(body, bounded=False)


@app.post("/sift/v1/embeddings")
def sift_embeddings(body: dict):
    _check_clipstral_model(body)
    return _embeddings(body, bounded=True)


def _embeddings(body: dict, *, bounded: bool):
    items: list[tuple[str, object]] = []  # ("text", str) | ("image", PIL)
    inp = body.get("input")
    if isinstance(inp, str):
        inp = [inp]
    if inp is not None and not isinstance(inp, list):
        raise HTTPException(400, "input must be a string or a list of strings")
    for s in inp or []:
        if not isinstance(s, str):
            raise HTTPException(400, "input must be strings (token arrays are not supported)")
        items.append(("image", decode_image(s)) if is_image_uri(s) else ("text", s))
    messages = body.get("messages") or []
    if bounded and messages:
        if inp is not None or not isinstance(messages, list) or body.get("add_special_tokens", False) is not False:
            raise HTTPException(400, "expected unframed image conversations")
        conversations = messages if isinstance(messages[0], list) else [messages]
        items.extend(("image", _pure_image(conversation)) for conversation in conversations)
    else:
        for msg in messages:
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
    texts = [(i, s) for i, (k, s) in enumerate(items) if k == "text"]
    if texts:
        arr, tokens = embed_texts([s for _, s in texts], bounded=bounded)
        for (i, _), v in zip(texts, arr):
            vecs[i] = v
    for i, (k, img) in enumerate(items):
        if k == "image":
            vecs[i], count = embed_image(img)
            tokens += count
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
    prompt = template.replace("{}", query.strip())
    q = embed_texts([prompt])[0][0]
    q = q / np.linalg.norm(q)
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
    return {"status": "ok", "loaded": [name for name, model in (
        ("clipstral-text-fallback", CLIPSTRAL_TEXT_FALLBACK),
        ("clipstral-image", CLIPSTRAL_IMAGE),
        ("deepgaze", DEEPGAZE),
    ) if model.loaded]}


@app.get("/v1/models")
def models():
    return {"object": "list", "data": [{"id": i, "object": "model", "owned_by": "wallpaper-vision"}
                                       for i in (CLIPSTRAL_ID, SALIENCY_ID)]}


@app.get("/sift/v1/models")
def sift_models():
    return {"object": "list", "data": [{"id": CLIPSTRAL_ID, "root": CLIPSTRAL_ID, "object": "model",
                                       "owned_by": "wallpaper-vision", "max_model_len": CLIPSTRAL_TEXT_MAX_TOKENS}]}


@app.exception_handler(HTTPException)
def http_error(_, exc: HTTPException):  # OpenAI-shaped errors, like the other backends
    return JSONResponse({"error": {"message": exc.detail, "type": "invalid_request_error"}},
                        status_code=exc.status_code)


def prepare_clipstral_text_checkpoint(cache: Path) -> Path:
    """Export the pinned text tower once in vLLM's Llama and Dense pooling layout."""
    from huggingface_hub import snapshot_download
    from safetensors.torch import safe_open, save_file

    destination = cache / CLIPSTRAL_REV / "llama-v1"
    if destination.is_dir():
        return destination
    source = Path(snapshot_download(CLIPSTRAL_REPO, revision=CLIPSTRAL_REV, local_files_only=True))
    config = json.loads((source / "config.json").read_text())
    hidden = config["text_dim"]
    heads = config["text_num_attention_heads"]
    head_dim = config["text_head_dim"]
    layers = config["text_num_hidden_layers"]
    if config["projection_dim"] != CLIPSTRAL_DIM or config["eos_token_id"] != 2:
        raise ValueError(f"Unexpected Clipstral projection or tokenizer in {CLIPSTRAL_ID}")

    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="export-", dir=destination.parent) as tmp:
        staging = Path(tmp) / "model"
        dense = staging / "2_Dense"
        dense.mkdir(parents=True)
        weights = {}
        with safe_open(source / "model.safetensors", framework="pt", device="cpu") as checkpoint:
            for name in checkpoint.keys():  # noqa: SIM118 - safe_open exposes keys()
                if not name.startswith("text_model.") or name == "text_model.text_projection.weight":
                    continue
                weight = checkpoint.get_tensor(name)
                if name.endswith(("q_proj.weight", "k_proj.weight")):
                    # Interleaved rotary pairs become Llama's split-half rotary rows.
                    weight = weight.view(heads, head_dim // 2, 2, hidden).transpose(1, 2)
                    weight = weight.reshape(heads * head_dim, hidden).contiguous()
                weights["model." + name.removeprefix("text_model.")] = weight
            projection = checkpoint.get_tensor("text_model.text_projection.weight")
            if len(weights) != layers * 9 + 2 or projection.shape != (CLIPSTRAL_DIM, hidden):
                raise ValueError(f"Unexpected Clipstral weights in {CLIPSTRAL_ID}")
            save_file(weights, staging / "model.safetensors", metadata={"format": "pt", "source_revision": CLIPSTRAL_REV})
            save_file({"linear.weight": projection}, dense / "model.safetensors", metadata={"format": "pt"})
        (staging / "config.json").write_text(json.dumps({
            "architectures": ["LlamaModel"],
            "model_type": "llama",
            "hidden_size": hidden,
            "intermediate_size": config["text_intermediate_size"],
            "num_hidden_layers": layers,
            "num_attention_heads": heads,
            "num_key_value_heads": heads,
            "head_dim": head_dim,
            "vocab_size": config["text_vocab_size"],
            "rms_norm_eps": config["text_norm_eps"],
            "hidden_act": "silu",
            "rope_parameters": {"rope_type": "default", "rope_theta": config["text_rope_theta"]},
            "bos_token_id": 1,
            "eos_token_id": config["eos_token_id"],
            "max_position_embeddings": CLIPSTRAL_TEXT_MAX_TOKENS,
            "dtype": "bfloat16",
            "tie_word_embeddings": False,
        }))
        (staging / "modules.json").write_text(json.dumps([
            {"idx": 2, "path": "2_Dense", "type": "sentence_transformers.models.Dense"},
        ]))
        (dense / "config.json").write_text(json.dumps({
            "in_features": hidden,
            "out_features": CLIPSTRAL_DIM,
            "bias": False,
        }))
        for name in ("tokenizer.json", "tokenizer_config.json", "special_tokens_map.json"):
            shutil.copyfile(source / name, staging / name)
        try:
            staging.rename(destination)
        except OSError:
            if not destination.is_dir():
                raise
    return destination


if __name__ == "__main__" and len(sys.argv) == 3 and sys.argv[1] == "--prepare-clipstral-text":
    print(prepare_clipstral_text_checkpoint(Path(sys.argv[2])))
elif __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host=os.environ.get("HOST", "127.0.0.1"), port=int(os.environ.get("PORT", "8019")),
                log_level="warning")
