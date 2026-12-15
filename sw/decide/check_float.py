"""
Step 1: the hand-written float model must give the same numbers as ONNX.

  python check_float.py ~/Documents/decide
"""

import json
import os
import sys

import numpy as np

DECIDE = os.path.expanduser(sys.argv[1] if len(sys.argv) > 1 else "~/Documents/decide")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, DECIDE)
sys.path.insert(0, HERE)
os.chdir(DECIDE)
os.environ.setdefault("DECIDE_THREADS", "1")

from decide.student_runtime import StudentRuntime  # noqa: E402
from model_np import Net  # noqa: E402  (HERE is on sys.path as the script dir)

rt = StudentRuntime(os.path.join(DECIDE, "artifacts/student"))
net = Net(os.path.join(HERE, "weights.npz"), os.path.join(HERE, "weights_trees.json"))
rows = [json.loads(l) for l in open("tests/similar20.jsonl")] + [json.loads(l) for l in open("tests/foreign_set.jsonl")]
worst = {"route": 0.0, "approve": 0.0, "grounded": 0.0}
for r in rows[:12]:
    for d in ("route", "approve", "grounded"):
        feed = rt.encode(d, r["state"])
        ro, ao, go = rt.sess.run(["route", "approve", "grounded"], feed)
        rn, an, gn = net.forward(feed, None)
        worst["route"] = max(worst["route"], float(np.abs(ro[0] - rn).max()))
        worst["approve"] = max(worst["approve"], abs(float(ao[0]) - an))
        worst["grounded"] = max(worst["grounded"], abs(float(go[0]) - gn))
print("largest difference, hand-written float vs ONNX, over 12 tickets x 3 questions:")
for k, v in worst.items():
    print(f"  {k:9s} {v:.2e}")
