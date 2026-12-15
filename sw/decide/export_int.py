"""
Write every integer weight and SFU table into one little-endian file for the C version.

  python export_int.py weights.npz decide_int.bin

The layout is listed in LAYOUT below and read in the same order by decide_int.c.
"""

import sys

import os

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from int_model import EXP2_T, GELU_T, RECIP_T, RSQRT_T, IntWeights

W = dict(np.load(sys.argv[1]))
iw = IntWeights(W)
out = open(sys.argv[2], "wb")
LAYOUT = []


def put(name, arr, dtype):
    a = np.ascontiguousarray(arr).astype(dtype)
    assert np.array_equal(a.astype(np.int64), np.asarray(arr).astype(np.int64)), name + " does not fit " + str(dtype)
    b = a.tobytes()
    out.write(b + b"\0" * ((-len(b)) % 4))                     # keep every array 4-byte aligned
    LAYOUT.append((name, a.shape, np.dtype(dtype).name, len(b)))


out.write(b"DCD1")
put("global_layers", [1 if l in iw.glob else 0 for l in range(7)], np.int32)
put("emb_q", iw.emb_q, np.int8)
put("emb_m", iw.emb_m, np.int32)
put("cos", iw.cos, np.int16)
put("sin", iw.sin, np.int16)
put("rsqrt_t", RSQRT_T, np.int32)
put("recip_t", RECIP_T, np.int32)
put("exp2_t", EXP2_T, np.int32)
put("gelu_t", GELU_T, np.int32)
norms = ["emb_norm"] + [f"l{l}.attn_norm" for l in range(1, 7)] + [f"l{l}.mlp_norm" for l in range(7)] + ["final_norm"]
for n in norms:
    put(n + ".g", iw.norm[n][0], np.int32)
    put(n + ".b", iw.norm[n][1], np.int32)
for l in range(7):
    for k in ("wqkv", "wo", "wi", "wo2"):
        q, m = iw.mats[f"l{l}.{k}"]
        put(f"l{l}.{k}.q", q, np.int8)
        put(f"l{l}.{k}.m", m, np.int32)
for h in ("route_head", "approve_head.0", "approve_head.3", "grounded_head.0", "grounded_head.3"):
    q, m, b = iw.mats[h]
    put(h + ".q", q, np.int8)
    put(h + ".m", m, np.int32)
    put(h + ".b", b, np.int32)
out.close()
total = sum(x[3] for x in LAYOUT)
print(f"{len(LAYOUT)} arrays, {total:,} bytes")
