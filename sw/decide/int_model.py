"""
Decide with integer math only: the arithmetic LiLGPU will run.

Every number between steps is an int32 "Q16": the real value times 65536.
Sums and products inside a step use int64 (ARMv7 has SMULL/SMLAL for this).

  matmuls       int16 activations (one power-of-two shift per row) x int8 weights
                (one scale per output column, applied as an integer multiplier)
  attention     int8 Q and K (shift per row), uint8 probabilities, int8 V (shift per column)
  LayerNorm     integer mean and variance, 1/sqrt from the SFU
  softmax       2^x from the SFU (table + interpolation), 1/sum from the SFU
  GELU          SFU table with linear interpolation over [-8, 8)
  RoPE          int16 cos/sin table (Q14)
  mean pool     integer divide by the token count

The SFU functions are written as the integer algorithms a hardware unit would
use (small table + one Newton step), so the C version can match bit for bit.
The host (ARM) keeps: the tokenizer, the 71 tab features (sent in as Q16),
the flag terms, log-softmax, the trees and the policy.
"""

import numpy as np

D, H, HD, FF, WINDOW = 256, 4, 64, 384, 64
F = 16                      # fractional bits of every Q16 value
LOG2E_Q16 = 94548           # round(log2(e) * 65536)
EPS_Q32 = 42950             # round(1e-5 * 2^32): LayerNorm epsilon, in the variance's Q32 units
i64 = np.int64


# ----------------------------------------------------------------- helpers
def rshift(x, s):
    """Round-half-up shift right by s (left if s < 0). Works on int64 arrays."""
    x = np.asarray(x, dtype=i64)
    s = np.asarray(s, dtype=i64)
    pos = np.maximum(s, 0)
    r = np.where(pos > 0, (x + (np.left_shift(i64(1), np.maximum(pos - 1, 0)))) >> pos, x)
    return np.where(s < 0, x << np.maximum(-s, 0), r)


def bitlen(x):
    """Bits needed for |x| (0 -> 0). x: int64 array, |x| < 2^62."""
    x = np.abs(np.asarray(x, dtype=i64))
    n = np.zeros(x.shape, dtype=i64)
    for b in range(62, -1, -1):
        n = np.where((n == 0) & (x >= (i64(1) << b)), b + 1, n)
    return n


def div_round(a, b):
    """Round half away from zero, b > 0 (same rule as the C version)."""
    a = np.asarray(a, dtype=i64)
    return np.where(a >= 0, (a + b // 2) // b, -((-a + b // 2) // b))


def quant_pow2(x, bits, axis):
    """Q16 int -> `bits`-wide ints with one shift per row (axis=-1) or column (axis=0)."""
    m = np.abs(x).max(axis=axis, keepdims=True)
    s = np.maximum(bitlen(m) - (bits - 1), 0)
    lim = (1 << (bits - 1)) - 1
    return np.clip(rshift(x, s), -lim, lim), s


# ----------------------------------------------------------------- SFU
# Tables are built once, in integer form, and exported unchanged to the C version.
def _rsqrt_table():
    # 1/sqrt(x) for x = (i + 0.5) / 256, i = 64..255 (x in [0.25, 1)), Q14
    return np.array([int(round(2 ** 14 / np.sqrt((i + 0.5) / 256))) if i >= 64 else 0 for i in range(256)], dtype=i64)


def _recip_table():
    # 1/x for x = 0.5 + (i + 0.5) / 512, i = 0..255 (x in [0.5, 1)), Q14
    return np.array([int(round(2 ** 14 / (0.5 + (i + 0.5) / 512))) for i in range(256)], dtype=i64)


def _exp2_table():
    # 2^(k/256), k = 0..256, Q15
    return np.array([int(round(2 ** 15 * 2 ** (k / 256))) for k in range(257)], dtype=i64)


def _gelu_table():
    from math import erf, sqrt
    xs = [-8 + k / 64 for k in range(1025)]
    return np.array([int(round(65536 * 0.5 * x * (1 + erf(x / sqrt(2))))) for x in xs], dtype=i64)


RSQRT_T, RECIP_T, EXP2_T, GELU_T = _rsqrt_table(), _recip_table(), _exp2_table(), _gelu_table()
SFU_COUNT = {"rsqrt": 0, "recip": 0, "exp2": 0, "gelu": 0}


def sfu_rsqrt(v):
    """v int64 > 0 -> (m, e): 1/sqrt(v) ~= m * 2^-e, m about 16 bits."""
    v = np.asarray(v, dtype=i64)
    SFU_COUNT["rsqrt"] += v.size
    sh = bitlen(v) - 32
    sh = sh + (sh & 1)                                   # even, so the exponent halves exactly
    vn = np.where(sh < 0, v << np.maximum(-sh, 0), v >> np.maximum(sh, 0))   # [2^30, 2^32)
    idx = np.clip(vn >> 24, 64, 255)
    y = RSQRT_T[idx] << 10                               # Q24, value in (1, 2]
    x = vn >> 8                                          # Q24, value in [0.25, 1)
    # one Newton step: y = y * (3 - x * y^2) / 2
    y2 = (y * y) >> 24
    xy2 = (y2 * x) >> 24
    y = (y * ((3 << 24) - xy2)) >> 25
    m = rshift(y, 9)                                     # Q15
    return m, 31 + sh // 2


def sfu_recip(v):
    """v int64 > 0 -> (m, e): 1/v ~= m * 2^-e."""
    v = np.asarray(v, dtype=i64)
    SFU_COUNT["recip"] += v.size
    sh = bitlen(v) - 32
    vn = np.where(sh < 0, v << np.maximum(-sh, 0), v >> np.maximum(sh, 0))   # [2^31, 2^32)
    idx = (vn >> 23) & 0xFF
    y = RECIP_T[idx] << 10                               # Q24, value in (1, 2]
    x = vn >> 8                                          # Q24, value in [0.5, 1)
    y = (y * ((2 << 24) - ((x * y) >> 24))) >> 24        # Newton: y = y * (2 - x*y)
    m = rshift(y, 9)                                     # Q15
    return m, 47 + sh


def sfu_exp2(t):
    """t Q16 <= 0 -> 2^t in Q15 (0 .. 32768)."""
    t = np.asarray(t, dtype=i64)
    SFU_COUNT["exp2"] += t.size
    ip = t >> 16                                         # floor, <= 0
    fp = t & 0xFFFF
    k, fr = fp >> 8, fp & 0xFF
    v = EXP2_T[k] + (((EXP2_T[k + 1] - EXP2_T[k]) * fr + 128) >> 8)    # Q15, 1..2
    n = -ip
    return np.where(n > 30, 0, rshift(v, np.minimum(n, 30)))


def sfu_gelu(x):
    """x Q16 -> GELU(x) Q16, table over [-8, 8) with step 1/64."""
    x = np.asarray(x, dtype=i64)
    SFU_COUNT["gelu"] += x.size
    u = x + (8 << 16)
    inr = (u >= 0) & (u < (16 << 16))
    uc = np.clip(u, 0, (16 << 16) - 1)
    i, fr = uc >> 10, uc & 1023
    y = GELU_T[i] + (((GELU_T[i + 1] - GELU_T[i]) * fr + 512) >> 10)
    return np.where(inr, y, np.where(u < 0, 0, x))


# ----------------------------------------------------------------- weights
class IntWeights:
    """Integer copies of every weight, built from the float arrays."""

    def __init__(self, W):
        self.glob = set(int(x) for x in W["global_layers"])
        self.mats = {}
        for k, w in W.items():
            if k.startswith("l") and k.split(".")[-1] in ("wqkv", "wo", "wi", "wo2"):
                self.mats[k] = self._mat(w)
        for h in ("route_head", "approve_head.0", "approve_head.3", "grounded_head.0", "grounded_head.3"):
            self.mats[h] = self._mat(W[h + ".w"].T)                          # stored [in, out]
            self.mats[h] += (np.rint(W[h + ".b"].astype(np.float64) * 65536).astype(i64),)
        self.norm = {k[:-2]: (np.rint(W[k].astype(np.float64) * 65536).astype(i64),
                              np.rint(W[k[:-2] + ".b"].astype(np.float64) * 65536).astype(i64))
                     for k in W if k.endswith("norm.w")}
        e = W["emb"].astype(np.float64)
        s = np.abs(e).max(axis=1, keepdims=True) / 127
        s = np.where(s == 0, 1.0, s)
        self.emb_q = np.clip(np.rint(e / s), -127, 127).astype(np.int8)
        self.emb_m = np.rint(s[:, 0] * 2 ** 24).astype(i64)                # per-word multiplier, Q24
        f = np.arange(192)[:, None] * W["inv_freq"].astype(np.float64)[None, :]
        self.cos = np.rint(np.cos(np.concatenate([f, f], -1)) * 2 ** 14).astype(i64)   # [192, 64] Q14
        self.sin = np.rint(np.sin(np.concatenate([f, f], -1)) * 2 ** 14).astype(i64)

    @staticmethod
    def _mat(w):
        w = w.astype(np.float64)
        s = np.abs(w).max(axis=0) / 127
        s = np.where(s == 0, 1.0, s)
        q = np.clip(np.rint(w / s), -127, 127).astype(i64)
        return (q, np.rint(s * 2 ** 24).astype(i64))                       # int8 values, Q24 column multipliers


# ----------------------------------------------------------------- the network
class IntNet:
    def __init__(self, W):
        self.w = IntWeights(W)
        self.stats = {"max_acc_linear": 0, "max_acc_attn": 0, "max_q16": 0, "max_i64": 0}
        self.count = {"mac_linear": 0, "mac_attn": 0}

    def _track(self, key, x):
        self.stats[key] = max(self.stats[key], int(np.abs(x).max()))

    def linear(self, x, key):
        """x Q16 [T, K] -> Q16 [T, N]."""
        mat = self.w.mats[key]
        qw, mw = mat[0], mat[1]
        qx, s = quant_pow2(x, 16, axis=-1)
        acc = qx @ qw
        self._track("max_acc_linear", acc)
        self.count["mac_linear"] += qx.shape[0] * qx.shape[1] * qw.shape[1]
        prod = acc * mw
        self._track("max_i64", prod)
        y = rshift(prod, 24 - s)
        if len(mat) == 3:
            y = y + mat[2]
        self._track("max_q16", y)
        return y

    def layernorm(self, x, name):
        g, b = self.w.norm[name]
        mean = rshift(x.sum(axis=-1, keepdims=True), 8)                           # / 256 as a shift
        d = x - mean
        var = rshift((d * d).sum(axis=-1, keepdims=True), 8) + EPS_Q32           # Q32
        self._track("max_i64", (d * d).sum(axis=-1))
        m, e = sfu_rsqrt(var)
        z = rshift(d * m, e - 16)                                                # Q16
        return rshift(z * g, 16) + b

    def rope(self, x, T):
        c, s = self.w.cos[:T][None], self.w.sin[:T][None]                         # [1, T, 64]
        x1, x2 = x[..., :32], x[..., 32:]
        rot = np.concatenate([-x2, x1], axis=-1)
        return rshift(x * c + rot * s, 14)

    def softmax_pv(self, scores, allowed, v):
        """scores Q16 [T, T], v Q16 [T, 64] -> Q16 [T, 64]."""
        sc = np.where(allowed, scores, np.iinfo(np.int64).min // 4)
        mx = sc.max(axis=-1, keepdims=True)
        t = rshift((sc - mx) * LOG2E_Q16, 16)
        e = np.zeros_like(t)
        e[allowed] = sfu_exp2(t[allowed])                                        # Q15, only where allowed
        tot = e.sum(axis=-1, keepdims=True)
        m, ex = sfu_recip(tot)
        p = np.minimum(rshift(e * m, ex - 8), 255)                               # uint8, p * 256
        qv, sv = quant_pow2(v, 8, axis=0)
        acc = p @ qv
        self._track("max_acc_attn", acc)
        self.count["mac_attn"] += p.shape[0] * p.shape[1] * qv.shape[1]
        return rshift(acc, 8 - sv)                                               # Q16

    def attention(self, xn, l):
        T = xn.shape[0]
        qkv = self.linear(xn, f"l{l}.wqkv").reshape(T, 3, H, HD)
        Q = self.rope(qkv[:, 0].transpose(1, 0, 2), T)
        K = self.rope(qkv[:, 1].transpose(1, 0, 2), T)
        V = qkv[:, 2].transpose(1, 0, 2)
        ii, jj = np.meshgrid(np.arange(T), np.arange(T), indexing="ij")
        allowed = np.ones((T, T), bool) if l in self.w.glob else (np.abs(ii - jj) <= WINDOW)
        out = np.zeros((H, T, HD), dtype=i64)
        for h in range(H):
            qq, sq = quant_pow2(Q[h], 8, axis=-1)
            qk, sk = quant_pow2(K[h], 8, axis=-1)
            acc = qq @ qk.T
            self._track("max_acc_attn", acc)
            self.count["mac_attn"] += T * T * HD
            scores = rshift(acc, 16 + 3 - sq - sk.T)                            # x 0.125, back to Q16
            out[h] = self.softmax_pv(scores, allowed, V[h])
        return self.linear(out.transpose(1, 0, 2).reshape(T, D), f"l{l}.wo")

    def encoder(self, ids):
        x = rshift(self.w.emb_q[ids].astype(i64) * self.w.emb_m[ids][:, None], 8)   # Q16
        x = self.layernorm(x, "emb_norm")
        for l in range(7):
            xn = x if l == 0 else self.layernorm(x, f"l{l}.attn_norm")
            x = x + self.attention(xn, l)
            xn = self.layernorm(x, f"l{l}.mlp_norm")
            hm = self.linear(xn, f"l{l}.wi")
            x = x + self.linear(rshift(sfu_gelu(hm[:, :FF]) * hm[:, FF:], 16), f"l{l}.wo2")
            self._track("max_q16", x)
        x = self.layernorm(x, "final_norm")
        return div_round(x.sum(axis=0), x.shape[0])                              # mean pool, Q16

    def head2(self, v, a, b):
        return self.linear(sfu_gelu(self.linear(v[None], a)), b)[0, 0]

    def forward(self, ids, tab_q16):
        """ids [T], tab_q16 [71] -> (route logits Q16 [5], approve_net Q16, grounded_net Q16)."""
        h = self.encoder(np.asarray(ids, dtype=i64))
        route = self.linear(h[None], "route_head")[0]
        ht = np.concatenate([h, tab_q16.astype(i64)])
        return route, self.head2(ht, "approve_head.0", "approve_head.3"), self.head2(ht, "grounded_head.0", "grounded_head.3")
