# Build against the locally available, already qualified vLLM image.
ARG BASE_IMAGE=sift-audit-provider308:audio-position
FROM ${BASE_IMAGE}
COPY . /opt/gemma-native-jpeg
RUN python3 -m pip install --no-index --no-deps --no-build-isolation /opt/gemma-native-jpeg
ENV VLLM_MEDIA_CONNECTOR=gemma_native_jpeg
