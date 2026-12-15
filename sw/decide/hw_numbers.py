"""
Step 4: what LiLGPU needs to run Decide, from the integer model.

  python hw_numbers.py

Counts are formulas in T (tokens per request), checked against the totals the
C version counted over all 372 test requests (inputs.bin). Times use the
assumptions printed at the end; they are estimates, not measurements.
"""

import os

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
D, FF, H, HD, NL, TAB, W = 256, 384, 4, 64, 7, 71, 64
GLOBAL, LOCAL = 3, 4


def allowed_local(T):
    i = np.arange(T)
    return int((np.minimum(i + W, T - 1) - np.maximum(i - W, 0) + 1).sum())


def counts(T):
    per_tok = D * 3 * D + D * D + D * 2 * FF + FF * D                  # Wqkv, Wo, Wi, Wo2
    heads = D * 5 + 2 * ((D + TAB) * 256 + 256)
    allowed = GLOBAL * T * T + LOCAL * allowed_local(T)               # per head
    return {
        "mac_linear": NL * T * per_tok + heads,                       # int16 x int8
        "mac_attn_full": NL * H * 2 * T * T * HD,                     # as counted (full rows)
        "mac_attn_needed": H * 2 * allowed * HD,                      # only the allowed window
        "rsqrt": 15 * T,                                              # LayerNorms: emb + 6 attn + 7 mlp + final
        "recip": NL * H * T,                                          # one per softmax row
        "exp2": H * allowed,
        "gelu": NL * FF * T + 2 * 256,
    }


# ---- read the token counts of the 372 test requests and check the formulas
raw = np.fromfile(os.path.join(HERE, "inputs.bin"), dtype=np.int32)
n, Ts, pos = int(raw[0]), [], 1
for _ in range(n):
    T = int(raw[pos]); Ts.append(T); pos += 1 + T + TAB
tot = {k: sum(counts(T)[k] for T in Ts) for k in counts(1)}
C_COUNTED = {"mac_linear": 45728728064, "mac_attn_full": 1711972864, "rsqrt": 175665,
             "recip": 327908, "exp2": 13333732, "gelu": 31669632}
print(f"formulas vs C counts over {n} requests:",
      "all match" if all(tot[k] == v for k, v in C_COUNTED.items()) else {k: (tot[k], v) for k, v in C_COUNTED.items()})

# ---- memory
sizes = {
    "encoder weights (int8)": NL * (D * 3 * D + D * D + D * 2 * FF + FF * D),
    "encoder column multipliers (int32)": NL * (3 * D + D + 2 * FF + D) * 4,
    "LayerNorm gains + biases (int32)": 15 * 2 * D * 4,
    "word table (int8)": 50368 * D,
    "word table multipliers (int32)": 50368 * 4,
    "heads (int8 + int32)": (D * 5 + 2 * ((D + TAB) * 256 + 256)) + (5 + 2 * 257) * 8,
    "RoPE cos/sin (int16)": 2 * 192 * HD * 2,
    "SFU tables (as int32)": (256 + 256 + 257 + 1025) * 4,
}
print("\nMEMORY")
for k, v in sizes.items():
    print(f"  {k:40s} {v / 1024:9.1f} KB")
print(f"  {'total file':40s} {os.path.getsize(os.path.join(HERE, 'decide_int.bin')) / 1024:9.1f} KB")


def scratch(T, tile=None):
    """Bytes live at the peak (MLP step), all activations int32 Q16."""
    t = T if tile is None else min(T, tile)
    resid = T * D * 4                                                 # the residual stream, always whole
    kv = 2 * T * D                                                    # int8 K and V for attention, whole
    mlp = t * (D * 2 + 2 * FF * 4 + FF * 4)                           # int16 input, Wi out, GELU*gate out
    att = t * (3 * D * 4) + T * HD * 4                                # qkv for a tile + one head's V
    return resid + max(mlp, att + kv)


per = {T: counts(T) for T in (32, 45, 52, 68, 92, 192)}
print("\nPER REQUEST (T = tokens)")
print(f"  {'T':>4} {'MAC linear':>12} {'MAC attn':>11} {'exp2':>9} {'GELU':>9} {'rsqrt':>6} {'recip':>6} "
      f"{'scratch whole':>14} {'scratch, 32-token tiles':>24}")
for T, c in per.items():
    print(f"  {T:4d} {c['mac_linear']:12,} {c['mac_attn_needed']:11,} {c['exp2']:9,} {c['gelu']:9,} {c['rsqrt']:6,} {c['recip']:6,} "
          f"{scratch(T) / 1024:11.0f} KB {scratch(T, 32) / 1024:21.0f} KB")
print(f"  test requests: T min {min(Ts)}, median {int(np.median(Ts))}, max {max(Ts)}; Decide allows up to 192")

# ---- time estimates under stated assumptions
CLK, PES, UTIL = 250e6, 192, 0.90
HP_BYTES_S = 544 * 1024 / 0.46e-3                                    # one HP port, from the Part 3 budget
weights_per_req = sizes["encoder weights (int8)"] + sizes["encoder column multipliers (int32)"] + sizes["heads (int8 + int32)"]
print(f"\nTIME ESTIMATES ({CLK / 1e6:.0f} MHz, {PES} PEs {int(UTIL * 100)}% busy, HP port {HP_BYTES_S / 1e9:.2f} GB/s)")
print(f"  {'T':>4} {'array ms':>9} {'SFU ms @1/cycle':>16} {'@4/cycle':>9} {'@16/cycle':>10} {'weights DMA ms, 2 ports':>24}")
for T, c in per.items():
    arr = (c["mac_linear"] + c["mac_attn_needed"]) / (PES * CLK * UTIL) * 1e3
    sfu = c["exp2"] + c["gelu"] + c["rsqrt"] + c["recip"]
    dma = (weights_per_req + T * D) / (2 * HP_BYTES_S) * 1e3
    print(f"  {T:4d} {arr:9.2f} {sfu / CLK * 1e3:16.2f} {sfu / 4 / CLK * 1e3:9.2f} {sfu / 16 / CLK * 1e3:10.2f} {dma:24.2f}")

print("\nBIT WIDTHS SEEN (from compare_c.py over all test requests)")
for k, v in {"linear sums (int16 x int8)": 121253277, "attention sums (int8 x int8, uint8 x int8)": 140279,
             "stored Q16 values": 233349051, "largest int64 value (LayerNorm sum of squares)": 13942856815495301}.items():
    print(f"  {k:45s} {v:>22,}  -> {int(v).bit_length() + 1} bits with sign")
