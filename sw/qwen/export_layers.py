"""Export packed weights for the single-token 24-layer board test."""

import argparse
from pathlib import Path

import gguf
import numpy as np


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--token", type=int, default=785)
    args = parser.parse_args()
    reader = gguf.GGUFReader(args.model)
    tensors = {tensor.name: tensor for tensor in reader.tensors}
    embedding = tensors["token_embd.weight"]
    if not 0 <= args.token < embedding.shape[1]:
        parser.error("token outside model vocabulary")

    def floats(name):
        tensor = tensors[name]
        return gguf.dequantize(tensor.data, tensor.tensor_type).astype("<f4")

    with args.output.open("wb") as output:
        gguf.dequantize(embedding.data[args.token], embedding.tensor_type).astype("<f4").tofile(output)
        for layer in range(24):
            prefix = f"blk.{layer}."
            for name in ("attn_norm.weight", "attn_q.bias", "attn_k.bias",
                         "attn_v.bias", "ffn_norm.weight"):
                floats(prefix + name).tofile(output)
            for name in ("attn_q", "attn_k", "attn_v", "attn_output",
                         "ffn_gate", "ffn_up", "ffn_down"):
                tensor = tensors[prefix + name + ".weight"]
                if tensor.tensor_type != gguf.GGMLQuantizationType.Q4_0:
                    raise ValueError(f"{tensor.name} is {tensor.tensor_type.name}, expected Q4_0")
                cols, rows = map(int, tensor.shape)
                blocks = tensor.data.reshape(rows, cols // 32, 18).transpose(1, 0, 2)
                blocks.tofile(output)
        floats("output_norm.weight").tofile(output)


if __name__ == "__main__":
    main()
