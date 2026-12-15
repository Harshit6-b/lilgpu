"""
Step 2: how much do Decide's answers change when its math becomes integer?

  python measure_int.py ~/Documents/decide

For every number format it runs Decide's own test tickets through the full
pipeline (same tokenizer, policy, guardrails and trees) and reports:
  * the judges' score with latency fixed at full marks, so only the answers count
  * how many answers differ from the original float model
  * the largest change in a reported probability
"""

import json
import os
import random
import sys
import time

import numpy as np

DECIDE = os.path.expanduser(sys.argv[1] if len(sys.argv) > 1 else "~/Documents/decide")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, DECIDE)
sys.path.insert(0, HERE)
os.chdir(DECIDE)
os.environ.setdefault("DECIDE_THREADS", "1")

import decide.student_runtime as srt  # noqa: E402
from app import State  # noqa: E402
from decide.scoring import score  # noqa: E402
from model import DecisionModel  # noqa: E402
from model_np import Net, Quant  # noqa: E402

DECISIONS = ("route", "approve", "grounded")
NET = Net(os.path.join(HERE, "weights.npz"), os.path.join(HERE, "weights_trees.json"))
MODE = {"q": "onnx"}
_orig_logits = srt.StudentRuntime.logits


def patched_logits(self, decision, state):
    if MODE["q"] == "onnx":
        return _orig_logits(self, decision, state)
    state = {k: (v[: srt.MAX_FIELD_CHARS] if isinstance(v, str) else v) for k, v in (state or {}).items()}
    feed = self.encode(decision, state)
    if MODE["q"] == "int":
        r, a, g = int_forward(feed)
    else:
        r, a, g = NET.forward(feed, None if MODE["q"] == "float" else MODE["q"])
    if decision == "route":
        return np.asarray(r, dtype=np.float64)
    return float(a) if decision == "approve" else float(g)


INT = None


def int_forward(feed):
    """GPU part fully in integers; the host part (log-softmax, flags, trees) in float, as on the ARM."""
    global INT
    if INT is None:
        from int_model import IntNet
        INT = IntNet(NET.W)
    tab = feed["tab"][0].astype(np.float64)
    r, a_net, g = INT.forward(feed["input_ids"][0], np.rint(tab * 65536).astype(np.int64))
    r = r / 65536.0
    r = r - (np.log(np.exp(r - r.max()).sum()) + r.max())
    g = g / 65536.0 + float(NET.W["grounded_flag_w"]) * tab[int(NET.W["flag_idx"])] \
        + float(NET.W["grounded_scope_w"]) * tab[int(NET.W["scope_idx"])]
    a = NET.trees_eval(np.concatenate([[a_net / 65536.0], feed["stage_x"][0].astype(np.float64)]).astype(np.float32))
    return r, a, g


srt.StudentRuntime.logits = patched_logits


def load(path):
    raw = open(path, encoding="utf-8").read().strip()
    return json.loads(raw) if raw.startswith("[") else [json.loads(l) for l in raw.splitlines() if l.strip()]


def ask(model, d, st):
    if d == "route":
        v, probs, conf, ab = model.route(st)
        return {"type": "choice", "value": v, "probs": {k: float(p) for k, p in probs.items()},
                "confidence": float(conf), "abstain": bool(ab)}
    v, p, ab = getattr(model, d)(st)
    return {"type": "binary", "value": bool(v), "p_true": float(p), "abstain": bool(ab)}


def run_set(model, recs):
    """Same call order and metric as test.py, latency score fixed at 1."""
    plan = [(i, d) for i in range(len(recs)) for d in DECISIONS]
    random.Random(7).shuffle(plan)
    states = [State(**(r.get("state") or {})).model_dump() for r in recs]
    got = {(i, d): ask(model, d, states[i]) for i, d in plan}
    order = {d: [i for i, dd in plan if dd == d] for d in DECISIONS}
    outs = {d: [got[i, d] for i in order[d]] for d in DECISIONS}
    aligned = [{"labels": {d: recs[order[d][k]]["labels"][d] for d in DECISIONS}} for k in range(len(recs))]
    total, parts, _ = score(aligned, outs, latency_score=1.0)
    return total, got


def run_cases(model, cases):
    got, ok = {}, 0
    for c in cases:
        st = State(**c["state"]).model_dump()
        got[c["id"]] = ask(model, c["decision"], st)
        ok += got[c["id"]]["value"] == c["expect"]
    return ok, got


def prob(resp):
    return resp["confidence"] if resp["type"] == "choice" else resp["p_true"]


SETS = [("similar20", "tests/similar20.jsonl"), ("foreign40", "tests/foreign_set.jsonl")]
CASES = [("judge", "tests/judge_cases.json"), ("complex", "tests/complex_cases.json")]
FORMATS = [
    ("original (ONNX, float)", "onnx"),
    ("int8 weights x int16 activations", Quant(8, None, 16)),
    ("  same, attention in int8", Quant(8, None, 16, attn_bits=8)),
    ("int8 weights x int8 activations", Quant(8, None, 8)),
    ("block32 int4, power-of-two scale, x int16", Quant(4, 32, 16)),
    ("block32 int4, any-value scale, x int16", Quant(4, 32, 16, pow2=False)),
    ("block16 int4, any-value scale, x int16", Quant(4, 16, 16, pow2=False)),
    ("plain int4 (one scale per column), x int16", Quant(4, None, 16)),
    ("FULL INTEGER (matmuls, LN, softmax, GELU, RoPE)", "int"),
]

ONLY = sys.argv[2] if len(sys.argv) > 2 else ""          # optional: run only formats whose label contains this
FORMATS = [f for f in FORMATS if f[1] == "onnx" or ONLY in f[0]]
model = DecisionModel("artifacts")
data = {n: load(p) for n, p in SETS}
cases = {n: load(p) for n, p in CASES}
base = None
rows = []
for label, q in FORMATS:
    MODE["q"] = q
    t0 = time.time()
    res = {n: run_set(model, recs) for n, recs in data.items()}
    cres = {n: run_cases(model, cs) for n, cs in cases.items()}
    answers = {}
    for n, (_, got) in res.items():
        answers.update({(n, k): v for k, v in got.items()})
    for n, (_, got) in cres.items():
        answers.update({(n, k): v for k, v in got.items()})
    if base is None:
        base = answers
    flips = sum(answers[k]["value"] != base[k]["value"] for k in base)
    abst = sum(answers[k]["abstain"] != base[k]["abstain"] for k in base)
    dp = max(abs(prob(answers[k]) - prob(base[k])) for k in base)
    acc = (q.stats["max_acc_linear"], q.stats["max_acc_attn"]) if isinstance(q, Quant) else (0, 0)
    rows.append((label, res["similar20"][0], res["foreign40"][0], cres["judge"][0], cres["complex"][0],
                 flips, abst, dp, acc, len(base)))
    print(f"{label:42s} similar20 {res['similar20'][0]:6.2f}  foreign40 {res['foreign40'][0]:6.2f}  "
          f"judge {cres['judge'][0]}/{len(cases['judge'])}  complex {cres['complex'][0]}/{len(cases['complex'])}  "
          f"answers changed {flips}/{len(base)}  abstain changed {abst}  max prob change {dp:.3f}  "
          f"largest sum: weights {acc[0]:,} attention {acc[1]:,} ({time.time() - t0:.0f} s)", flush=True)

json.dump(rows, open(os.path.join(HERE, "measure_int_results%s.json" % ("_" + ONLY.strip().replace(" ", "_") if ONLY else "")), "w"), indent=1)
