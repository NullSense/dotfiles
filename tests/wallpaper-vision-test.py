"""Verify ranking without GPU models using the wallpaper-vision lock's Python environment."""
import base64
import importlib.util
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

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
        self.vllm.assert_called_once_with(["a painting of storm"])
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


if __name__ == "__main__":
    unittest.main()
