"""Verify ranking without GPU models using the wallpaper-vision lock's Python environment."""
import importlib.util
import tempfile
import unittest
from pathlib import Path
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
            patch.object(vision, "embed_texts", return_value=(np.array([[1.0, 0.0]]), 3))
        )

    def test_scope_applies_before_top_k(self):
        result = vision.rank({**self.request, "sources": ["second", "first", "first", "unknown"]})
        self.assertEqual(result["results"], [{"id": "first", "score": 0.7071}])
        self.embed.assert_called_once_with(["a painting of storm"])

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


if __name__ == "__main__":
    unittest.main()
