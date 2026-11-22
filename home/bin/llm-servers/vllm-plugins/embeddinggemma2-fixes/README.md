# EmbeddingGemma 2 fixes on stock vLLM

`vllm-embeddinggemma2` runs `embeddinggemma2:vllm-v0.34.0`: the stock `vllm/vllm-openai:v0.34.0`
image plus two patches that upstream still lacks. The image shares every base layer with the
plain vLLM image, so it adds about 150 KB on disk.

| Patch | Bug | Test |
|---|---|---|
| `gemma4-audio-position.patch` | transformers 5.22.2 computes Gemma's audio relative-position timescales in the default dtype. vLLM builds the tower under bf16, so every audio vector shifts. | `tests/test_audio_position.py` (stock v0.34 fails it) |
| `opencv-stream-lifetime.patch` | vLLM's OpenCV loader passes a temporary `BytesIO` to `cv2.VideoCapture` and never releases the capture. The native binding borrows the stream until `release()`. | `tests/test_opencv_stream.py` |

Both are ports of the patches in the earlier sift provider image (nightly 8cbd5d03 and
transformers 5.19.0). That image's third patch, the `triton-prefill-smem` plugin, is upstream
since v0.34 (vllm-project/vllm#60942).

The build applies the patches with `--fuzz=0` and runs both tests, so a base bump that moves
the patched lines fails the build instead of silently mispatching.

```sh
docker build --network none -t embeddinggemma2:vllm-v0.34.0 .
```

After a rebuild, put the new image ID in the wrapper's `VLLM_IMAGE` default. Before switching,
re-run vector parity against the live server for text, images, audio, video and joint
image+audio. Sift's index holds vectors from the old image; the 2026-11-22 switch measured a
minimum cosine of 0.9998 (audio) with identical token counts.
