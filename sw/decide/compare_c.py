"""
Step 3: the C version must give exactly the same integers as int_model.py.

  python compare_c.py ~/Documents/decide

Builds inputs.bin from every test request (all four test sets, all three
questions), runs ./decide_int on it, and compares every output integer with
the Python integer model.
"""

import json
import os
import subprocess
import sys
import time

import numpy as np

DECIDE = os.path.expanduser(sys.argv[1] if len(sys.argv) > 1 else "~/Documents/decide")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, DECIDE)
sys.path.insert(0, HERE)
os.chdir(DECIDE)

from app import State  # noqa: E402
from decide.student_runtime import StudentRuntime  # noqa: E402
from int_model import IntNet  # noqa: E402


def load(path):
    raw = open(path, encoding="utf-8").read().strip()
    return json.loads(raw) if raw.startswith("[") else [json.loads(l) for l in raw.splitlines() if l.strip()]


rt = StudentRuntime(os.path.join(DECIDE, "artifacts/student"))
states = [State(**r["state"]).model_dump() for f in ("tests/similar20.jsonl", "tests/foreign_set.jsonl") for r in load(f)]
states += [State(**c["state"]).model_dump() for f in ("tests/judge_cases.json", "tests/complex_cases.json") for c in load(f)]
reqs = []
for st in states:
    for d in ("route", "approve", "grounded"):
        feed = rt.encode(d, st)
        tab = np.rint(feed["tab"][0].astype(np.float64) * 65536).astype(np.int64)
        reqs.append((feed["input_ids"][0].astype(np.int64), tab))

with open(os.path.join(HERE, "inputs.bin"), "wb") as f:
    f.write(np.int32(len(reqs)).tobytes())
    for ids, tab in reqs:
        f.write(np.int32(len(ids)).tobytes() + ids.astype(np.int32).tobytes() + tab.astype(np.int32).tobytes())

net = IntNet(dict(np.load(os.path.join(HERE, "weights.npz"))))
t0 = time.time()
want = []
for ids, tab in reqs:
    r, a, g = net.forward(ids, tab)
    want.append(np.concatenate([r, [a, g]]).astype(np.int64))
want = np.array(want)
t_py = time.time() - t0

t0 = time.time()
p = subprocess.run([os.path.join(HERE, "decide_int"), os.path.join(HERE, "decide_int.bin"),
                    os.path.join(HERE, "inputs.bin"), os.path.join(HERE, "outputs.bin")],
                   capture_output=True, text=True)
t_c = time.time() - t0
print(p.stderr.strip())
if p.returncode:
    sys.exit("C version failed")
got = np.fromfile(os.path.join(HERE, "outputs.bin"), dtype=np.int32).reshape(-1, 7).astype(np.int64)
diff = got != want
print(f"{len(reqs)} requests, {diff.size} output integers: {int(diff.sum())} differ "
      f"(Python {t_py:.1f} s, C {t_c:.2f} s, C per request {1000 * t_c / len(reqs):.1f} ms)")
if diff.any():
    i = int(np.argwhere(diff.any(axis=1))[0, 0])
    print("first mismatch at request", i, "\n want", want[i], "\n got ", got[i])
    sys.exit(1)
print("python model stats:", net.stats, net.count)
