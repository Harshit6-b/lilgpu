"""Score a full board logits dump with Decide's tokenizer, policy and labels."""

import argparse
import json
from pathlib import Path
import struct
import sys

import numpy as np

from model_np import Net


HERE = Path(__file__).resolve().parent
DECISIONS = ("route", "approve", "grounded")


def records(path):
    text = path.read_text().strip()
    return json.loads(text) if text.startswith("[") else [
        json.loads(line) for line in text.splitlines() if line.strip()
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logits", type=Path, help="Q16 logits dumped by run_decide_board.tcl")
    parser.add_argument("--decide", type=Path, default=Path.home() / "Documents/decide")
    args = parser.parse_args()
    sys.path.insert(0, str(args.decide.resolve()))
    from app import State
    from decide.scoring import score
    from model import DecisionModel

    model = DecisionModel(str(args.decide / "artifacts"))
    if model.backend != "student" or not model.net.stage_in_graph:
        raise SystemExit("The evaluation fixtures require Decide's student model with its approve stage")
    post = Net(HERE / "weights.npz", HERE / "weights_trees.json")
    tests = args.decide / "tests"
    labeled = [(name, records(tests / filename)) for name, filename in (
        ("similar20", "similar20.jsonl"), ("foreign", "foreign_set.jsonl")
    )]
    cases = [(name, records(tests / f"{name}_cases.json")) for name in ("judge", "complex")]
    count = 3 * sum(len(items) for _, items in labeled + cases)
    raw = args.logits.read_bytes()
    if len(raw) != count * 7 * 4:
        raise SystemExit(f"Expected {count} complete requests, got {len(raw)} output bytes")
    logits = np.frombuffer(raw, dtype="<i4").reshape(count, 7)
    reference = np.frombuffer((HERE / "outputs.bin").read_bytes(), dtype="<i4").reshape(count, 7)
    print(f"CPU parity: {np.count_nonzero(logits != reference)} differing logits out of {logits.size}")
    fixture = (HERE / "inputs.bin").read_bytes()
    if fixture[:4] != struct.pack("<i", count):
        raise SystemExit("Saved input count differs from the evaluation suite")
    position = 4
    row = 0

    def ask(item):
        nonlocal position, row
        state = State(**item["state"]).model_dump()
        current = {}
        for decision in DECISIONS:
            feed = model.net.encode(decision, state)
            tab = feed["tab"][0].astype(np.float64)
            ids = np.asarray(feed["input_ids"][0], dtype="<i4")
            request = struct.pack("<i", ids.size) + ids.tobytes() + np.rint(tab * 65536).astype("<i4").tobytes()
            if request != fixture[position:position + len(request)]:
                raise SystemExit(f"Encoded request {row + 1} differs from the board input fixture")
            position += len(request)
            values = logits[row].astype(np.float64) / 65536
            row += 1
            if decision == "route":
                route = values[:5] - values[:5].max()
                z = route - np.log(np.exp(route).sum())
            elif decision == "approve":
                z = post.trees_eval(np.concatenate(([values[5]], feed["stage_x"][0])).astype(np.float32))
            else:
                z = values[6] + float(post.W["grounded_flag_w"]) * tab[int(post.W["flag_idx"])]
                z += float(post.W["grounded_scope_w"]) * tab[int(post.W["scope_idx"])]
            # Apply the shipped decision policy and guardrails to these logits.
            original = model._logit
            model._logit = lambda *_: z
            try:
                if decision == "route":
                    value, probs, confidence, abstain = model.route(state)
                    current[decision] = dict(value=value, probs=probs, confidence=confidence, abstain=abstain)
                else:
                    value, p, abstain = getattr(model, decision)(state)
                    current[decision] = dict(value=value, p_true=p, abstain=abstain)
            finally:
                model._logit = original
        return current

    for name, items in labeled:
        answers = [ask(item) for item in items]
        grouped = {d: [answer[d] for answer in answers] for d in DECISIONS}
        total, _, _ = score(items, grouped, latency_score=1.0)
        accuracy = ", ".join(
            f"{d} {sum(item['labels'][d] == result['value'] for item, result in zip(items, grouped[d]))}/{len(items)}"
            for d in DECISIONS
        )
        print(f"{name}: {accuracy}; judge score {total:.2f} (fixed latency component)")
    for name, items in cases:
        correct = sum(ask(item)[item["decision"]]["value"] == item["expect"] for item in items)
        print(f"{name}: {correct}/{len(items)} correct")
    if position != len(fixture):
        raise SystemExit("Unconsumed bytes in the board input fixture")


if __name__ == "__main__":
    main()
