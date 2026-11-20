import unittest
from io import BytesIO
from unittest.mock import patch

import numpy as np
import torch
from PIL import Image
from vllm.multimodal.media.image import ImageMediaIO

from gemma_native_jpeg.connector import NativeJpegIO, _image_loader


def encode(image, fmt="JPEG", **kwargs):
    output = BytesIO()
    image.save(output, format=fmt, **kwargs)
    return output.getvalue()


class NativeJpegTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.scene = Image.new("RGB", (2400, 1800), "white")
        cls.scene.paste((17, 31, 49), (0, 0, 901, 755))

    def test_eligible_pixels_and_all_exif_orientations(self):
        for orientation in range(1, 9):
            with self.subTest(orientation=orientation):
                exif = Image.Exif()
                exif[274] = orientation
                data = encode(self.scene, exif=exif, progressive=True)
                actual = NativeJpegIO().load_bytes(data)
                expected = ImageMediaIO().load_bytes(data)
                self.assertIs(actual.original_bytes, data)
                self.assertIsInstance(actual.media, torch.Tensor)
                np.testing.assert_array_equal(
                    actual.media.permute(1, 2, 0).numpy(), np.asarray(expected.media)
                )

    def test_fallback_formats_and_small_rgb(self):
        for image, fmt in [(self.scene, "PNG"), (self.scene.convert("L"), "JPEG"),
                           (self.scene.convert("CMYK"), "JPEG"),
                           (self.scene.resize((198, 117)), "JPEG")]:
            with self.subTest(fmt=fmt, mode=image.mode, size=image.size):
                data = encode(image, fmt)
                actual = NativeJpegIO().load_bytes(data)
                self.assertIsInstance(actual.media, Image.Image)
                np.testing.assert_array_equal(actual.media, ImageMediaIO().load_bytes(data).media)

    def test_request_options_use_stock_loader_result(self):
        data = encode(self.scene)
        for loader in (NativeJpegIO(None), NativeJpegIO("L"),
                       NativeJpegIO(rgba_background_color=[5, 7, 13])):
            with self.subTest(mode=loader.image_mode, options=loader.kwargs):
                self.assertIsInstance(loader.load_bytes(data).media, Image.Image)

    def test_bad_image_and_truncation_follow_normal_error(self):
        for data in (b"not an image", encode(self.scene)[:1000]):
            with self.assertRaises(ValueError):
                NativeJpegIO().load_bytes(data)

    def test_original_pixel_limit_is_applied(self):
        with patch("vllm.envs.VLLM_MAX_IMAGE_PIXELS", 1024):
            with self.assertRaisesRegex(ValueError, "exceed"):
                NativeJpegIO().load_bytes(encode(self.scene))

    def test_backend_failure_uses_stock_decode(self):
        with patch("gemma_native_jpeg.connector.decode_jpeg", side_effect=RuntimeError("decoder")):
            self.assertIsInstance(NativeJpegIO().load_bytes(encode(self.scene)).media, Image.Image)

    def test_subclass_or_other_modality_loader_preserved(self):
        class OtherImageLoader(ImageMediaIO):
            pass

        for loader in (OtherImageLoader(), object()):
            self.assertIs(_image_loader(loader), loader)
