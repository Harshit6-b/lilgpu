"""Check whether an actual model file and KV cache fit the ZC702 DDR budget.

This is a capacity gate, not a claim that LiLGPU can execute the model.
"""
import argparse
from pathlib import Path

MIB = 1024 * 1024


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("weights", type=Path, help="actual model weight file or folder")
    p.add_argument("--layers", type=int, required=True)
    p.add_argument("--kv-heads", type=int, required=True)
    p.add_argument("--head-dim", type=int, required=True)
    p.add_argument("--context", type=int, required=True)
    p.add_argument("--kv-bytes", type=int, default=2, help="bytes per key/value element")
    p.add_argument("--ddr-mib", type=int, default=1024)
    p.add_argument("--reserve-mib", type=int, default=128,
                   help="A9, code, activations, logits and DMA reserve; measure later")
    a = p.parse_args()
    if any(v <= 0 for v in (a.layers, a.kv_heads, a.head_dim, a.context,
                            a.kv_bytes, a.ddr_mib, a.reserve_mib)):
        p.error("all sizes and dimensions must be positive")
    if a.weights.is_file():
        weight_bytes = a.weights.stat().st_size
    elif a.weights.is_dir():
        files = list(a.weights.glob("*.safetensors")) or list(a.weights.glob("*.gguf"))
        if not files:
            p.error("weight directory contains no .safetensors or .gguf files")
        weight_bytes = sum(f.stat().st_size for f in files)
    else:
        p.error("weight path does not exist")
    kv_per_token = 2 * a.layers * a.kv_heads * a.head_dim * a.kv_bytes
    kv_bytes = a.context * kv_per_token
    budget = a.ddr_mib * MIB
    reserve = a.reserve_mib * MIB
    total = weight_bytes + kv_bytes + reserve
    max_context = max(0, (budget - weight_bytes - reserve) // kv_per_token)
    print(f"weights: {weight_bytes / MIB:.1f} MiB")
    print(f"KV cache: {kv_bytes / MIB:.1f} MiB ({kv_per_token} bytes/token)")
    print(f"reserve: {a.reserve_mib} MiB")
    print(f"total: {total / MIB:.1f} / {a.ddr_mib} MiB")
    print(f"max context under this reserve: {max_context} tokens")
    print("FIT" if total <= budget else "DOES NOT FIT")
    raise SystemExit(0 if total <= budget else 1)


if __name__ == "__main__":
    main()
