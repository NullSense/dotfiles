# Native JPEG input for EmbeddingGemma 2

This optional service image decodes large RGB JPEGs directly into full-resolution CPU tensors. Gemma's image processor still selects the grid, resizes, patches and normalizes the pixels. The connector uses vLLM's normal media fetch, format allowlist and pixel limit. Request-specific loader options, other image formats, small images, image-ID overrides, and decoder errors use the stock loader. Audio and video keep their existing loaders.

The qualified base is the local image used by the EmbeddingGemma 2 launcher, vLLM 0.31.1rc1.dev173+g8cbd5d030, with model and tokenizer revision `914f7f89142e33e77833254d9c9b90c3cef7303b`. Verify the base image before building. Run these commands in this directory.

```sh
base=sift-audit-provider308:audio-position
test "$(docker image inspect --format '{{.Id}}' "$base")" = sha256:8d1b08d28ab26fcb6b9fbb821ec227df51df6a3b9f4ab85c55c2785137a54349 &&
  docker build --network none --build-arg BASE_IMAGE="$base" -t embeddinggemma2-native-jpeg:qualified .
docker run --rm --entrypoint python3 embeddinggemma2-native-jpeg:qualified \
  -m unittest discover -s /opt/gemma-native-jpeg/tests -v
```

Select the image with the existing launcher's `VLLM_IMAGE` option. The regular launcher removes a container whose name matches `CONTAINER_NAME` before starting. Benchmark one Gemma server at a time. The service operator can schedule a sequential comparison, record the current image and restore it after the run. If the shared server must stay available, use its existing endpoint for measurements of the deployed image.

At this vLLM pin, the outer cache hash includes the model and input modality. Its nested raw-byte hash uses a different tag for a tensor and a PIL image. A new process has a fresh processor cache. Use separate cache namespaces if an external cache is introduced. Requalify this plugin on any change to the service image, model, media contract or cache implementation.
