"""Generate a LiLGPU benchmark header from Tiny3TPU showcase artifacts."""

import argparse
from pathlib import Path

import numpy as np


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifacts", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    with np.load(args.artifacts / "trained.npz") as model, np.load(args.artifacts / "samples.npz") as samples:
        w, b, x, labels = model["qweights"], model["qbias"], samples["inputs"], samples["labels"]
        expected = np.load(args.artifacts / "expected.npy")
        if (w.shape, b.shape, x.shape, labels.shape, expected.shape) != ((784, 10), (10,), (20, 784), (20,), (20, 10)):
            raise ValueError("unexpected Tiny3TPU classifier artifact dimensions")
        scale = np.float32(127 * model["weight_scale"])
        scores = x.astype(np.int32) @ w.astype(np.int32) + b
        np.testing.assert_array_equal((scores.astype(np.float32) / scale).view(np.uint32), expected.view(np.uint32))

    def array(kind, name, data):
        values = data.ravel().tolist()
        rows = [",".join(str(v) for v in values[i:i + 32]) for i in range(0, len(values), 32)]
        return f"static const {kind} {name}[{len(values)}] = {{\n" + ",\n".join(rows) + "\n};\n"

    args.output.write_text(
        "/* Generated from Tiny3TPU's public MNIST showcase artifacts. */\n"
        + f"static const float logit_scale = {float(scale).hex()}f;\n"
        + array("int8_t", "qweights", w) + array("int32_t", "qbias", b)
        + array("int8_t", "samples", x) + array("uint8_t", "labels", labels)
        + array("uint32_t", "expected", expected.view(np.uint32))
    )


if __name__ == "__main__":
    main()
