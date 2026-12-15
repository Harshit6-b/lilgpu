"""Export an offline Q4_0 dot-product test from the pinned Qwen GGUF.

Use the gguf-py package from the same llama.cpp checkout as the CPU reference.
This fixture is for the matrix datapath check, before using prompt activations.
"""

import argparse
import json
from pathlib import Path
import struct

import gguf
import numpy as np


def write_activation_fixture(tensors, weights, token, path):
    embedding = tensors["token_embd.weight"]
    norm = tensors["blk.0.attn_norm.weight"]
    x = gguf.dequantize(embedding.data[token], embedding.tensor_type).astype(np.float32)
    gamma = gguf.dequantize(norm.data, norm.tensor_type).astype(np.float32)
    normalized = (x * (1 / np.sqrt(np.mean(x * x) + np.float32(1e-6)))) * gamma

    # Q8_0 block layout is FP16 scale followed by 32 signed bytes.
    acts = gguf.quantize(normalized, gguf.GGMLQuantizationType.Q8_0).reshape(-1, 34)
    a_scales = acts[:, :2].copy().view("<f2").reshape(-1).astype(np.float32)
    a_s8 = acts[:, 2:].copy().view(np.int8)
    b_scales = weights[:, :, :2].copy().view("<f2").reshape(weights.shape[:2]).astype(np.float32)
    packed = weights[:, :, 2:]
    b_s8 = np.concatenate((packed & 15, packed >> 4), axis=2).astype(np.int8) - 8
    block_sums = np.einsum("rgi,gi->rg", b_s8.astype(np.int32), a_s8.astype(np.int32))
    projection = np.sum(block_sums.astype(np.float32) * b_scales * a_scales, axis=1)

    # Independent float dot over the dequantized operands checks block ordering.
    a_float = gguf.dequantize(acts.reshape(-1), gguf.GGMLQuantizationType.Q8_0)
    b_float = gguf.dequantize(weights.reshape(896, -1), gguf.GGMLQuantizationType.Q4_0)
    np.testing.assert_allclose(projection, b_float @ a_float, atol=1e-5, rtol=1e-5)
    bias_tensor = tensors["blk.0.attn_q.bias"]
    bias = gguf.dequantize(bias_tensor.data, bias_tensor.tensor_type)
    np.savez(path, token_id=np.int32(token), normalized_fp32=normalized, activation_int8=a_s8,
             activation_scale=a_scales, weight_scale=b_scales, expected_block_sums=block_sums,
             expected_projection=projection, expected_projection_with_bias=projection + bias)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--token", type=int, help="also export a real first-layer activation for this token ID")
    parser.add_argument("--activation-fixture", type=Path)
    args = parser.parse_args()
    if (args.token is None) != (args.activation_fixture is None):
        parser.error("--token and --activation-fixture must be used together")
    model = gguf.GGUFReader(args.gguf, mode="r")
    name = "blk.0.attn_q.weight"
    tensors = {tensor.name: tensor for tensor in model.tensors}
    tensor = tensors[name]
    if tensor.tensor_type != gguf.GGMLQuantizationType.Q4_0 or list(tensor.shape) != [896, 896]:
        raise ValueError(f"unexpected {name} format: {tensor.tensor_type.name}, {tensor.shape}")

    # One input group, four output rows. Use alternating positive and negative
    # inputs to exercise each block's sign handling and second half.
    inputs = [((i * 37 + 11) % 255) - 127 for i in range(32)]
    rows = []
    blocks = tensor.data.reshape(896, 896 // 32, 18)
    for row in range(4):
        block = blocks[row, 0].tobytes()
        scale = struct.unpack_from("<e", block)[0]
        if not scale:
            raise ValueError(f"unexpected zero scale in row {row}")
        packed = block[2:]
        weights = [(v & 15) - 8 for v in packed] + [(v >> 4) - 8 for v in packed]
        expected = sum(x * w for x, w in zip(inputs, weights))
        decoded = gguf.dequantize(blocks[row, 0], tensor.tensor_type)
        np.testing.assert_array_equal(decoded, np.asarray(weights, dtype=np.float32) * scale)
        np.testing.assert_allclose(np.dot(decoded, np.asarray(inputs, dtype=np.float32)),
                                   expected * scale, atol=1e-5, rtol=1e-6)
        rows.append(dict(row=row, packed_hex=block.hex(), scale=scale, signed_weights=weights,
                         expected_int32=expected, expected_scaled=expected * scale))

    result = dict(model=args.gguf.name, tensor=name, quantization="Q4_0",
                  input_group=0, input_int8=inputs, output_rows=rows)
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    if args.token is not None:
        if not 0 <= args.token < tensors["token_embd.weight"].data.shape[0]:
            parser.error("--token is outside the model vocabulary")
        write_activation_fixture(tensors, blocks, args.token, args.activation_fixture)


if __name__ == "__main__":
    main()
