# EmbeddingGemma 2 service image: stock vLLM + the two fixes upstream still lacks.
# Shares every base layer with the plain vLLM image; the overlay is ~150 KB.
#   gemma4-audio-position.patch   transformers: audio timescales in float32 on CPU
#   opencv-stream-lifetime.patch  vLLM: keep the BytesIO alive until the capture is released
# --fuzz=0 makes a base bump fail loudly instead of patching the wrong lines.
ARG BASE_IMAGE=vllm/vllm-openai:v0.34.0
FROM ${BASE_IMAGE}
COPY . /opt/embeddinggemma2-fixes
RUN cd /usr/local/lib/python3.12/dist-packages \
 && patch -p1 --forward --fuzz=0 < /opt/embeddinggemma2-fixes/gemma4-audio-position.patch \
 && patch -p1 --forward --fuzz=0 < /opt/embeddinggemma2-fixes/opencv-stream-lifetime.patch \
 && cd /opt/embeddinggemma2-fixes/tests \
 && HF_HUB_OFFLINE=1 OMP_NUM_THREADS=1 python3 -B test_audio_position.py \
 && python3 -B test_opencv_stream.py
ARG BASE_IMAGE
LABEL llm-servers.embeddinggemma2-fixes.base=${BASE_IMAGE}
