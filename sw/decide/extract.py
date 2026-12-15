"""
Pull every weight Decide needs out of its ONNX file into plain arrays.

  python extract.py ~/Documents/decide/artifacts/student/model.onnx.part00 weights.npz

Writes weights.npz (float32 arrays, one name per tensor) and trees.json (the
60 boosted trees of the approve stage, which run on the ARM host).
"""

import json
import sys

import numpy as np
import onnx
from onnx import numpy_helper

src, dst = sys.argv[1], sys.argv[2]
g = onnx.load_from_string(open(src, "rb").read()).graph
init = {t.name: numpy_helper.to_array(t) for t in g.initializer}
const = {}
for n in g.node:
    if n.op_type == "Constant":
        for a in n.attribute:
            if a.name == "value":
                const[n.output[0]] = numpy_helper.to_array(a.t)


def val(name):
    return init[name] if name in init else const[name]


W = {}
N_LAYERS = 7
for n in g.node:
    o = n.output[0]
    if n.op_type == "MatMul" and n.input[1] in init:
        # e.g. /net/encoder/layers.3/attn/Wqkv/MatMul_output_0
        part = o.split("/net/encoder/")[1]
        layer = int(part.split("/")[0].split(".")[1])
        kind = {"attn/Wqkv": "wqkv", "attn/Wo": "wo", "mlp/Wi": "wi", "mlp/Wo": "wo2"}["/".join(part.split("/")[1:3])]
        W[f"l{layer}.{kind}"] = val(n.input[1])                      # [in, out]
    elif n.op_type == "LayerNormalization":
        wname = n.input[1]                                           # net.encoder.<...>.weight
        key = wname.replace("net.encoder.", "").replace(".weight", "")
        key = key.replace("embeddings.norm", "emb_norm").replace("layers.", "l")
        W[key + ".w"], W[key + ".b"] = val(n.input[1]), val(n.input[2])
    elif n.op_type == "Gather" and n.input[0] in init and n.input[0].endswith("tok_embeddings.weight"):
        W["emb"] = val(n.input[0])
    elif n.op_type == "Mul" and o.endswith("rotary_emb/Mul_output_0"):
        W["inv_freq"] = val(n.input[1])
    elif n.op_type == "Gemm":
        head = n.input[1].replace("net.", "").replace(".weight", "")  # route_head, approve_head.0 ...
        W[head + ".w"], W[head + ".b"] = val(n.input[1]), val(n.input[2])   # w is [out, in]
    elif n.op_type == "Mul" and n.input[0] in init and init[n.input[0]].ndim == 0:
        W["grounded_flag_w" if "Mul_1" in o else "grounded_scope_w"] = val(n.input[0])
    elif n.op_type == "Gather" and o.endswith("/net/Gather_output_0"):
        W["flag_idx"] = np.array(int(val(n.input[1])))
    elif n.op_type == "Gather" and o.endswith("/net/Gather_1_output_0"):
        W["scope_idx"] = np.array(int(val(n.input[1])))
    elif n.op_type == "TreeEnsembleRegressor":
        t = {a.name: onnx.helper.get_attribute_value(a) for a in n.attribute}
        t = {k: (v.decode() if isinstance(v, bytes) else [x.decode() if isinstance(x, bytes) else x for x in v]
                 if isinstance(v, (list, tuple)) else v) for k, v in t.items()}
        json.dump(t, open(dst.replace(".npz", "") + "_trees.json", "w"))

# which layers attend to every token (global) and which only to |i-j| <= 64 (local)
glob = []
for n in g.node:
    if n.op_type == "Add" and "/attn/Add_2" in n.output[0]:
        layer = int(n.output[0].split("layers.")[1].split("/")[0])
        glob.append((layer, n.input[1].endswith("Where_1_output_0")))
W["global_layers"] = np.array([l for l, is_g in sorted(glob) if is_g])
np.savez(dst, **{k: np.asarray(v, dtype=np.float32 if np.asarray(v).dtype.kind == "f" else np.asarray(v).dtype) for k, v in W.items()})
for k in sorted(W):
    v = np.asarray(W[k])
    print(f"{k:28s} {str(v.shape):14s} {v.dtype}  " + (f"max|x| {np.abs(v).max():.4f}" if v.dtype.kind == 'f' else str(v.tolist())))
