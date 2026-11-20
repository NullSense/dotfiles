from io import BytesIO

import torch
from PIL import ExifTags
from torchvision.io import ImageReadMode, decode_jpeg
from vllm import envs
from vllm.multimodal.image import open_image
from vllm.multimodal.media.base import MediaWithBytes
from vllm.multimodal.media.connector import MediaConnector
from vllm.multimodal.media.image import ImageMediaIO


class NativeJpegIO(ImageMediaIO):
    def load_bytes(self, data):
        if (
            self.image_mode == "RGB"
            and not self.kwargs
            and data.startswith(b"\xff\xd8")
            and data.endswith(b"\xff\xd9")
        ):
            try:
                with open_image(BytesIO(data)) as header:
                    pixels = header.width * header.height
                    limit = envs.VLLM_MAX_IMAGE_PIXELS
                    eligible = (
                        header.format == "JPEG"
                        and header.mode == "RGB"
                        and pixels >= 4_000_000
                        and (limit <= 0 or pixels <= limit)
                        and len(data) < 3 * pixels
                        and ExifTags.Base.ImageID not in header.getexif()
                    )
                if eligible:
                    # decode_jpeg only reads its input. A private, writable buffer
                    # satisfies torch.frombuffer's contract and costs encoded bytes.
                    encoded = torch.frombuffer(bytearray(data), dtype=torch.uint8)
                    image = decode_jpeg(
                        encoded, ImageReadMode.RGB, apply_exif_orientation=True
                    )
                    return MediaWithBytes(image, data, None)
            except (OSError, ValueError, RuntimeError):
                # Keep vLLM's error classification and Pillow's format support.
                pass
        return super().load_bytes(data)


def _image_loader(loader):
    if type(loader) is ImageMediaIO:
        return NativeJpegIO(loader.image_mode, **loader.kwargs)
    return loader


class NativeJpegConnector(MediaConnector):
    """Delegate fetching, URL policies, limits and other modalities to vLLM."""

    def load_from_url(self, url, media_io, **kwargs):
        return super().load_from_url(url, _image_loader(media_io), **kwargs)

    async def load_from_url_async(self, url, media_io, **kwargs):
        return await super().load_from_url_async(url, _image_loader(media_io), **kwargs)
