"""
Largest value of every kind of number inside Decide, over all test inputs.
Picks the fixed-point formats for the integer version.

  python ranges.py ~/Documents/decide
"""

import collections
import json
import os
import sys

import numpy as np

DECIDE = os.path.expanduser(sys.argv[1] if len(sys.argv) > 1 else "~/Documents/decide")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, DECIDE)
sys.path.insert(0, HERE)
os.chdir(DECIDE)

from app import State  # noqa: E402
from decide.student_runtime import StudentRuntime  # noqa: E402
from model_np import Net  # noqa: E402

R = collections.defaultdict(float)
MIN = collections.defaultdict(lambda: np.inf)


def rec(name, x):
    x = np.asarray(x, dtype=np.float64)
    finite = x[np.isfinite(x)]
    if finite.size:
        R[name] = max(R[name], float(np.abs(finite).max()))
        MIN[name] = min(MIN[name], float(np.abs(finite[finite != 0]).min()) if np.any(finite != 0) else np.inf)


class RecNet(Net):
    def layernorm(self, x, w, b, eps=1e-5):
        rec("residual (LayerNorm input)", x)
        m = x.mean(-1, keepdims=True)
        v = ((x - m) ** 2).mean(-1, keepdims=True)
        rec("LayerNorm variance", v)
        y = super().layernorm(x, w, b, eps)
        rec("LayerNorm output", y)
        return y

    def linear(self, x, key, q, w=None):
        y = super().linear(x, key, q, w)
        kind = key.split(".")[-1] if key.startswith("l") else key
        rec(f"matmul out {kind}", y)
        return y

    def gelu(self, x):
        rec("GELU input", x)
        return super().gelu(x)

    def rope(self, x, pos):
        rec("q/k before RoPE", x)
        return super().rope(x, pos)


net = RecNet(os.path.join(HERE, "weights.npz"), os.path.join(HERE, "weights_trees.json"))
rt = StudentRuntime(os.path.join(DECIDE, "artifacts/student"))


def load(path):
    raw = open(path, encoding="utf-8").read().strip()
    return json.loads(raw) if raw.startswith("[") else [json.loads(l) for l in raw.splitlines() if l.strip()]


states = [State(**r["state"]).model_dump() for f in ("tests/similar20.jsonl", "tests/foreign_set.jsonl") for r in load(f)]
states += [State(**c["state"]).model_dump() for f in ("tests/judge_cases.json", "tests/complex_cases.json") for c in load(f)]
lens = []
# attention scores: patch in a recorder around softmax by recomputing in float
orig_att = Net.attention


def att(self, xn, layer, q):
    T = xn.shape[0]
    qkv = Net.linear(self, xn, f"l{layer}.wqkv", None).reshape(T, 3, 4, 64)
    pos = np.arange(T, dtype=np.float32)
    Q = Net.rope(self, qkv[:, 0].transpose(1, 0, 2), pos)
    K = Net.rope(self, qkv[:, 1].transpose(1, 0, 2), pos)
    rec("q/k after RoPE", Q), rec("q/k after RoPE", K), rec("v", qkv[:, 2])
    s = np.einsum("htd,hsd->hts", Q, K) * 0.125
    rec("attention score", s)
    rec("score minus row max", s - s.max(-1, keepdims=True))
    return orig_att(self, xn, layer, q)


RecNet.attention = att
for st in states:
    for d in ("route", "approve", "grounded"):
        feed = rt.encode(d, st)
        lens.append(feed["input_ids"].shape[1])
        rec("tab (host features)", feed["tab"])
        h = net.encoder(feed["input_ids"][0], None)
        rec("pooled vector", h)
print(f"{len(lens)} forward passes, tokens per request: min {min(lens)}, median {int(np.median(lens))}, max {max(lens)}")
for k in sorted(R):
    print(f"  {k:30s} max |x| {R[k]:12.4f}   smallest nonzero |x| {MIN[k]:.2e}")
