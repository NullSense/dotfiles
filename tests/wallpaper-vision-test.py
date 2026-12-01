"""Verify ranking without GPU models using the wallpaper-vision lock's Python environment."""
import base64
import importlib.util
import io
import tempfile
import unittest
from contextlib import nullcontext
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

import numpy as np
from fastapi import HTTPException

SERVER = Path(__file__).resolve().parents[1] / "home/bin/llm-servers/wallpaper-vision.py"
spec = importlib.util.spec_from_file_location("wallpaper_vision", SERVER)
vision = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vision)


class RankTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        path = Path(scratch.name) / "embeddings.npz"
        np.savez(
            path,
            source=["outside", "second", "first"],
            vector=[[1.0, 0.0], [0.0, 2.0], [1.0, 1.0]],
        )
        self.request = {"query": " storm ", "template": "a painting of {}", "vectors": str(path), "top_k": 1}
        self.embed = self.enterContext(
            patch.object(vision, "_native_embed_texts", return_value=(np.array([[1.0, 0.0]]), 3))
        )
        self.vllm = self.enterContext(patch.object(vision, "_vllm_text_embeddings", return_value=None))

    def test_scope_applies_before_top_k(self):
        result = vision.rank({**self.request, "sources": ["second", "first", "first", "unknown"]})
        self.assertEqual(result["results"], [{"id": "first", "score": 0.7071}])
        self.embed.assert_called_once_with(["a painting of storm"])

    def test_scoped_rank_uses_vllm_vector(self):
        self.vllm.return_value = (np.array([[0.0, 1.0]]), 3)
        result = vision.rank({**self.request, "sources": ["second", "first"]})
        self.assertEqual(result["results"], [{"id": "second", "score": 1.0}])
        self.vllm.assert_called_once_with(["a painting of storm"], bounded=False)
        self.embed.assert_not_called()

    def test_omitted_scope_searches_full_index(self):
        self.assertEqual(vision.rank(self.request)["results"], [{"id": "outside", "score": 1.0}])

    def test_empty_or_unknown_scope_skips_embedding(self):
        for sources in ([], ["unknown"]):
            with self.subTest(sources=sources):
                self.assertEqual(vision.rank({**self.request, "sources": sources})["results"], [])
        self.embed.assert_not_called()

    def test_bad_scope_is_rejected(self):
        for sources in (None, "first", [3]):
            with self.subTest(sources=sources), self.assertRaises(HTTPException) as error:
                vision.rank({**self.request, "sources": sources})
            self.assertEqual(error.exception.status_code, 400)
        self.embed.assert_not_called()


class VllmQueryEmbeddingTest(unittest.TestCase):
    def test_first_eos_and_pinned_model(self):
        vector = np.full(vision.CLIPSTRAL_DIM, 1 / np.sqrt(vision.CLIPSTRAL_DIM), dtype="<f4")
        response = {
            "model": vision.CLIPSTRAL_ID,
            "data": [{"index": 0, "embedding": base64.b64encode(vector).decode()}],
        }
        with (
            patch.object(vision.CLIPSTRAL_TOKENIZER, "get") as get_tokenizer,
            patch.object(vision.http.client, "HTTPConnection") as connection_class,
            patch.object(vision.json, "load", return_value=response),
        ):
            get_tokenizer.return_value.encode_batch.return_value = [SimpleNamespace(ids=[1, 142, 2, 505, 2])]
            connection = connection_class.return_value
            connection.getresponse.return_value.status = 200
            actual, tokens = vision._vllm_text_embeddings(["storm </s> hidden"])
            data = vision.json.loads(connection.request.call_args.kwargs["body"])
        self.assertEqual(data, {"model": vision.CLIPSTRAL_ID, "input": [[1, 142, 2]], "encoding_format": "base64"})
        self.assertEqual(tokens, 5)
        np.testing.assert_array_equal(actual, vector[None, :])


class SiftClipstralTest(unittest.TestCase):
    def test_identity_and_text_tokenizer(self):
        card, = vision.sift_models()["data"]
        self.assertEqual((card["id"], card["root"]), (vision.CLIPSTRAL_ID, vision.CLIPSTRAL_ID))
        with patch.object(vision.CLIPSTRAL_TOKENIZER, "get") as get:
            get.return_value.encode_batch.return_value = [SimpleNamespace(ids=[1, 82149, 2])]
            result = vision.tokenize({"model": vision.CLIPSTRAL_REPO, "prompt": "storm", "add_special_tokens": True})
            get.return_value.encode_batch.assert_called_once_with(["storm"], add_special_tokens=True)
        self.assertEqual(result, {"model": card["id"], "tokens": [1, 82149, 2],
                                  "count": 3, "max_model_len": card["max_model_len"]})

    def test_sift_refuses_overlength_text_even_with_an_early_eos(self):
        with patch.object(vision, "_text_sequences", return_value=[[1, 2] + [10] * 1022 + [2]]), \
                patch.object(vision, "_native_embed_texts") as fallback:
            with self.assertRaises(HTTPException) as error:
                vision.sift_embeddings({"model": vision.CLIPSTRAL_ID, "input": ["long"]})
            self.assertEqual(error.exception.status_code, 400)
            fallback.assert_not_called()

    def test_legacy_long_input_still_uses_fallback(self):
        with patch.object(vision, "_text_sequences", return_value=[[1] + [10] * 1024 + [2]]), \
                patch.object(vision, "_native_embed_texts", return_value=(np.ones((1, 2)), 1026)) as fallback:
            result = vision.embeddings({"input": ["long"]})
            fallback.assert_called_once_with(["long"])
            self.assertEqual(result["usage"]["prompt_tokens"], 1026)

    def test_tokenize_and_image_batch_usage_share_the_processor_output(self):
        def message(size):
            stream = io.BytesIO()
            vision.Image.new("RGB", size).save(stream, format="PNG")
            uri = "data:image/png;base64," + base64.b64encode(stream.getvalue()).decode()
            return [{"role": "user", "content": [{"type": "image_url", "image_url": {"url": uri}}]}]

        pixel = MagicMock()
        feature = MagicMock()
        feature.float.return_value.cpu.return_value.numpy.return_value = np.ones((1, 1024))
        image_model = MagicMock()
        image_model.get_image_features.return_value = feature

        def process(images):
            pixel.shape = (3, 448, 28 if images[0].width == 1 else 448)
            return {"pixel_values": [pixel]}

        narrow, square = message((1, 100)), message((12, 12))
        tower = {"dev": "cpu", "dtype": None, "model": image_model,
                 "torch": SimpleNamespace(inference_mode=nullcontext)}
        with patch.object(vision.CLIPSTRAL_PROCESSOR, "get", return_value=(process, 14)), \
                patch.object(vision.CLIPSTRAL_IMAGE, "get", return_value=tower) as get_model:
            self.assertEqual(vision.tokenize({"messages": narrow, "add_special_tokens": False,
                                             "add_generation_prompt": False})["count"], 64)
            get_model.assert_not_called()
            result = vision.sift_embeddings({"model": vision.CLIPSTRAL_REPO, "messages": [narrow, square],
                                             "add_special_tokens": False, "encoding_format": "base64"})
            self.assertEqual(result["usage"], {"prompt_tokens": 1088, "total_tokens": 1088})
            self.assertEqual([row["index"] for row in result["data"]], [0, 1])
            self.assertEqual(len(base64.b64decode(result["data"][0]["embedding"])), 4096)

    def test_refuses_unserved_model_and_framed_image(self):
        for body in ({"prompt": "", "model": "unserved"}, {"messages": [], "add_special_tokens": True}):
            with self.subTest(body=body), self.assertRaises(HTTPException) as error:
                vision.tokenize(body)
            self.assertEqual(error.exception.status_code, 400)


if __name__ == "__main__":
    unittest.main()
