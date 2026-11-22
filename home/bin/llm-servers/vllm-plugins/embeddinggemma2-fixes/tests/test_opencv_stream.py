"""Build-time CPU regression for opencv-stream-lifetime.patch.

OpenCV's Python stream binding borrows the BytesIO it is given until release(). Stock vLLM
v0.34 passes a temporary BytesIO and never releases the capture, so the stream can be freed
while the decoder still reads it. The patch makes open_video_capture a context manager that
owns the stream and releases the capture. This decodes a synthetic clip many times with
forced garbage collection in between.
"""
import gc
import os
import tempfile

import cv2
import numpy as np

from vllm.multimodal.video_decoders import opencv as ov

assert hasattr(ov.OpenCVVideoBackendMixin.open_video_capture(b"x"), "__enter__")

with tempfile.TemporaryDirectory() as tmp:
    path = os.path.join(tmp, "clip.mp4")
    writer = cv2.VideoWriter(path, cv2.VideoWriter_fourcc(*"mp4v"), 10.0, (64, 48))
    for i in range(20):
        writer.write(np.full((48, 64, 3), i * 12, dtype=np.uint8))
    writer.release()
    data = open(path, "rb").read()

for _ in range(50):
    meta = ov.OpenCVVideoBackendMixin.get_video_metadata(data)
    gc.collect()
    assert meta.total_frames_num == 20, meta
    with ov.OpenCVVideoBackendMixin.open_video_capture(data) as cap:
        gc.collect()
        ok, frame = cap.read()
        assert ok and frame.shape == (48, 64, 3)
try:
    with ov.OpenCVVideoBackendMixin.open_video_capture(b"not a video"):
        raise AssertionError("garbage opened")
except ValueError:
    pass
print("opencv stream lifetime: ok")
