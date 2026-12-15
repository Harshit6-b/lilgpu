"""Export prompt embeddings and the packed vocabulary projection for the ZC702."""

import argparse
from pathlib import Path
import struct

import gguf


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("tokens", nargs="+", type=int)
    args = parser.parse_args()
    if len(args.tokens) > 32:
        parser.error("the board runner supports up to 32 prompt tokens")

    tensors = {tensor.name: tensor for tensor in gguf.GGUFReader(args.model).tensors}
    embedding = tensors["token_embd.weight"]
    vocab = tensors["output.weight"]
    if tuple(vocab.shape) != (896, 151936) or vocab.tensor_type != gguf.GGMLQuantizationType.Q8_0:
        parser.error("expected the 896 × 151936 Q8_0 vocabulary projection")
    if tuple(embedding.shape) != tuple(vocab.shape):
        parser.error("unexpected embedding shape")
    if any(token < 0 or token >= vocab.shape[1] for token in args.tokens):
        parser.error("token outside model vocabulary")

    with args.output.open("wb") as output:
        output.write(struct.pack("<II", 0x51575031, len(args.tokens)))
        for token in args.tokens:
            gguf.dequantize(embedding.data[token], embedding.tensor_type).astype("<f4").tofile(output)
        cols, rows = map(int, vocab.shape)
        vocab.data.reshape(rows, cols // 32, 34).transpose(1, 0, 2).tofile(output)


if __name__ == "__main__":
    main()
