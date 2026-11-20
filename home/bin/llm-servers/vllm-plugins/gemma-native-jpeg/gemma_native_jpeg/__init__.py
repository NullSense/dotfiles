"""Opt in with VLLM_MEDIA_CONNECTOR=gemma_native_jpeg on the qualified model."""


def register():
    from vllm.multimodal.media.connector import MEDIA_CONNECTOR_REGISTRY

    from .connector import NativeJpegConnector

    MEDIA_CONNECTOR_REGISTRY.register("gemma_native_jpeg")(NativeJpegConnector)
