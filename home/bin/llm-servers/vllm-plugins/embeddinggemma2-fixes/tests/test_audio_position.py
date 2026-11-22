"""Build-time CPU regression for gemma4-audio-position.patch (ported from sift provider 308).

Gemma's audio relative-position timescales must be computed in float32 on CPU even when
vLLM constructs the tower under a bfloat16 default dtype or on the meta device; the stock
transformers code computes them in the default dtype and shifts every audio vector."""
import hashlib
import json
import math
from pathlib import Path

import numpy as np
import torch
import transformers
from transformers.models.gemma4.configuration_gemma4 import Gemma4AudioConfig, Gemma4Config

from transformers.models.gemma4 import modeling_gemma4 as gm
assert hashlib.sha256(Path(gm.__file__).read_bytes()).hexdigest() == "765b965bfbea4796abd5e26528ba00917ed9913da8f18fb4362db4ae391649b9"
reference_path = Path(__file__).with_name("hf-inv-timescales.npy")
reference = np.load(reference_path, allow_pickle=False)
assert reference.shape == (1, 1, 512) and reference.dtype == np.uint16
expected32 = torch.exp(torch.arange(512, dtype=torch.float32, device="cpu") * (-math.log(10000.0) / 511)).reshape(1, 1, 512)
expected16 = torch.from_numpy(reference.copy()).view(torch.bfloat16)
assert torch.equal(expected32.to(torch.bfloat16), expected16)
config = Gemma4AudioConfig(hidden_size=1024)
owner = gm.Gemma4PreTrainedModel(Gemma4Config())
cases = []

def verify(module, dtype, label):
    value = module.inv_timescales
    expected = expected16 if dtype == torch.bfloat16 else expected32
    assert value.device.type == "cpu" and value.dtype == dtype, label
    assert torch.equal(value, expected), label
    assert "inv_timescales" not in module.state_dict(), label
    assert "inv_timescales" in module._non_persistent_buffers_set, label
    cases.append({"case": label, "dtype": str(dtype), "device": str(value.device), "exact_values": value.numel()})

class TinyMaterialization(gm.Gemma4PreTrainedModel):
    # Only the actual positional module, no tower, checkpoint, or forward.
    def __init__(self):
        super().__init__(Gemma4Config())
        self.position = gm.Gemma4AudioRelPositionalEncoding(config)
        self.post_init()

original_dtype = torch.get_default_dtype()
try:
    for dtype in (torch.float32, torch.bfloat16):
        torch.set_default_dtype(dtype)
        module = gm.Gemma4AudioRelPositionalEncoding(config)
        verify(module, dtype, "constructor-" + str(dtype))
        module.inv_timescales.fill_(float("nan"))
        owner._init_weights(module)
        verify(module, dtype, "init-weights-" + str(dtype))
        with torch.device("meta"):
            module = gm.Gemma4AudioRelPositionalEncoding(config)
            assert module.inv_timescales.device.type == "meta"
            assert module.inv_timescales.dtype == dtype
        module.to_empty(device="cpu")
        module.inv_timescales.fill_(float("nan"))
        owner._init_weights(module)
        verify(module, dtype, "meta-to-empty-reinitialize-" + str(dtype))
        with torch.device("meta"), gm.init.no_init_weights():
            tiny = TinyMaterialization()
        # Exercise the actual HF materialization and missing-state initialization methods.
        tiny._move_missing_keys_from_meta_to_device(set(), {"": "cpu"}, None, None)
        assert tiny.position.inv_timescales.device.type == "cpu"
        tiny.position.inv_timescales.fill_(float("nan"))
        tiny._initialize_missing_keys(False)
        verify(tiny.position, dtype, "hf-materialization-and-missing-init-" + str(dtype))
finally:
    torch.set_default_dtype(original_dtype)
print(json.dumps({"cases": cases, "transformers": transformers.__version__, "torch": torch.__version__, "cuda_initialized": torch.cuda.is_initialized(), "checkpoint_loads": 0, "forwards": 0, "reference_sha256": hashlib.sha256(reference_path.read_bytes()).hexdigest(), "module": gm.__file__}, indent=2))
