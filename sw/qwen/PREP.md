# Qwen2.5-0.5B on LiLGPU

Use Qwen's `qwen2.5-0.5b-instruct-q4_0.gguf`, revision
`9217f5db79a29953eb74d5343926648285ec7e67`. The published file size is
428,730,208 bytes and the SHA-256 is
`7671c0c304e6ce5a7fc577bcb12aba01e2c155cc2efd29b2213c95b18edaf6ed`.
Keep it in `sw/qwen/artifacts/` and verify the hash before use.

## Memory budget to validate on the board

| Item | Budget |
| --- | ---: |
| Packed GGUF, one copy | 408.87 MiB |
| FP16 K/V cache, 128 token slots | 1.50 MiB |
| Proposed work area for metadata, activations, logits and DDR DMA staging | 96 MiB |
| Total before firmware and platform reservations | About 506.4 MiB |

These are planning allocations. The host reference reported a 76.44 MiB CPU
compute buffer at this context size; the 96 MiB reservation is a provisional
board budget, not a measured board allocation. The 1.50 MiB cache follows from 24 layers,
2 KV heads, 64 values per head, 2 arrays (K and V), and two bytes per value.
Keep the file packed in DDR and expand only the active tile. Check the actual
linker map and DMA buffer alignment before choosing board addresses. Plan for
scales and tensor types on a per-tensor basis; the GGUF name describes its
dominant quantization. Some tensors may need a separate path.

## First test when the ZC702 returns

Use the existing `gpu_front_debug_80` bitstream. Confirm the device ID, then
test a real group of coefficients from `blk.0.attn_q.weight`. Feed one group of
32 signed inputs to the matrix engine as two 16-element blocks. For each
output, compare the signed INT32 accumulator to an independent CPU dot product
before applying any floating-point scales. Q4_0 weights carry a scale per
32 values. Keep each group's dot product separate through scaling so groups with
different scales are combined correctly. Confirm DMA send and receive and report
matrix launch-to-done and total time separately.

Next, pin a tokenized prompt, capture the first normalized input from the CPU
reference, and validate the full first projection with the real activation.
Then implement the board runner for the full 24-layer model. Use the A9 for
embedding lookup, normalization, RoPE, attention and KV updates, SiLU, and
greedy selection where needed. Offload the verified matrix operations to LiLGPU.
Keep the full output vocabulary and all layers. The single-projection check is
a hardware milestone. The full-model milestone requires a completed decode with
reference logits and the same greedy token for the fixed prompt.

## CPU reference

Use llama.cpp revision `330962f16de2aa57a27a5a7ba391675f29841302`, CPU-only,
with a context of 128. The host helper `reference_logits.cpp` runs the prompt
`The capital of France is` without special tokens or a chat template. It prints
the prompt token IDs and greedy token and writes every float32 logit. Use the
same GGUF for host and board comparisons. FP32 logits may
differ slightly if accumulation order differs; require exact integer tile sums
at the hardware boundary and analyze numerical differences before accepting
full-model parity.

The verified CPU run produced prompt IDs `785 6722 315 9625 374` and greedy
token `12095` (` Paris`) with logit `17.3904381`. Its 151,936 logits are saved as
`artifacts/first_token_logits.f32`.

To reproduce, run from the repository root with `LLAMA_REF` pointing to a
checkout of that revision with `libllama` built under `build/bin`:

```bash
g++ -O2 -std=c++17 -Wno-deprecated-declarations \
  -I"$LLAMA_REF/include" -I"$LLAMA_REF/ggml/include" \
  sw/qwen/reference_logits.cpp -L"$LLAMA_REF/build/bin" \
  -Wl,-rpath,"$LLAMA_REF/build/bin" -lllama -o sw/qwen/artifacts/reference_logits

sw/qwen/artifacts/reference_logits \
  sw/qwen/artifacts/qwen2.5-0.5b-instruct-q4_0.gguf \
  sw/qwen/artifacts/first_token_logits.f32

PYTHONPATH="$LLAMA_REF/gguf-py" python3 sw/qwen/prepare_projection.py \
  sw/qwen/artifacts/qwen2.5-0.5b-instruct-q4_0.gguf \
  sw/qwen/projection_fixture.json --token 785 \
  --activation-fixture sw/qwen/artifacts/first_projection.npz
```
