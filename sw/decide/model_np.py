"""
Decide's network written out by hand in numpy, so every multiply can be
switched to the integer arithmetic LiLGPU will do.

  q = None                     -> plain float32, must match the ONNX graph
  q = Quant(w_bits=8, a_bits=16) etc. -> integer matmuls, see Quant below

What is integer in the quantized modes: every matmul (Wqkv, Wo, Wi, Wo2, the
two attention matmuls, the three heads) and the word-lookup table. What is
still float: LayerNorm, softmax, GELU, RoPE and the mean pool. On LiLGPU these
become integer kernels on the lanes; that is a separate, later measurement.
"""

import json
from dataclasses import dataclass, field
from typing import Optional

import numpy as np

D, H, HD, FF = 256, 4, 64, 384
WINDOW = 64                      # local layers see tokens with |i - j| <= 64


def erf(x):
    """Abramowitz & Stegun 7.1.26, |error| < 1.5e-7 (numpy has no erf)."""
    sgn = np.sign(x)
    a = np.abs(x)
    t = 1.0 / (1.0 + 0.3275911 * a)
    y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * np.exp(-a * a)
    return sgn * y


@dataclass
class Quant:
    w_bits: int = 8              # weight width: 8 or 4
    w_block: Optional[int] = None  # None = one scale per output column; 32 = one power-of-two scale per 32 inputs
    a_bits: int = 16             # activation width going into each matmul: 8 or 16
    attn_bits: Optional[int] = None  # width of Q, K, P, V in the two attention matmuls (None = a_bits)
    pow2: bool = True            # block scales are powers of two (a shift); False = any value
    stats: dict = field(default_factory=lambda: {"max_acc": 0, "max_acc_attn": 0, "max_acc_linear": 0})

    def name(self):
        w = f"W{self.w_bits}" + (f"-block{self.w_block}" if self.w_block else "")
        return f"{w} x A{self.a_bits}"


def _qmax(bits):
    return 2 ** (bits - 1) - 1


def quant_rows(x, bits):
    """Symmetric, one scale per row (per token). Returns ints and scales."""
    s = np.abs(x).max(axis=-1, keepdims=True) / _qmax(bits)
    s = np.where(s == 0, 1.0, s)
    return np.clip(np.rint(x / s), -_qmax(bits), _qmax(bits)).astype(np.int64), s


def quant_cols(w, bits):
    """Symmetric, one scale per column (per output channel)."""
    s = np.abs(w).max(axis=0, keepdims=True) / _qmax(bits)
    s = np.where(s == 0, 1.0, s)
    return np.clip(np.rint(w / s), -_qmax(bits), _qmax(bits)).astype(np.int64), s


class Net:
    def __init__(self, npz, trees_json):
        self.W = dict(np.load(npz))
        self.glob = set(int(x) for x in self.W["global_layers"])
        self.trees = json.load(open(trees_json))
        self._prep = {}

    # ---------------------------------------------------------------- matmul
    def _wq(self, key, w, q):
        """Quantized copy of a weight, cached per (key, format)."""
        ck = (key, q.w_bits, q.w_block, q.pow2)
        if ck not in self._prep:
            if q.w_block is None:
                self._prep[ck] = quant_cols(w, q.w_bits)
            else:
                k, n = w.shape
                b = q.w_block
                pad = (-k) % b                                       # e.g. 327 inputs -> 352, zeros at the end
                wb = np.concatenate([w, np.zeros((pad, n), w.dtype)]).reshape((k + pad) // b, b, n)
                amax = np.abs(wb).max(axis=1, keepdims=True)
                # power-of-two shared scale (a shift in hardware), chosen so amax fits
                if q.pow2:
                    s = np.exp2(np.ceil(np.log2(np.where(amax == 0, 1e-30, amax) / _qmax(q.w_bits))))
                else:
                    s = np.where(amax == 0, 1.0, amax / _qmax(q.w_bits))
                qi = np.clip(np.rint(wb / s), -_qmax(q.w_bits), _qmax(q.w_bits)).astype(np.int64)
                self._prep[ck] = (qi, s)
        return self._prep[ck]

    def linear(self, x, key, q, w=None):
        """x [T, K] @ W [K, N]."""
        w = self.W[key] if w is None else w
        if q is None:
            return x @ w
        qx, sx = quant_rows(x, q.a_bits)
        qw, sw = self._wq(key, w, q)
        if q.w_block is None:
            acc = qx @ qw
            q.stats["max_acc_linear"] = max(q.stats["max_acc_linear"], int(np.abs(acc).max()))
            return acc * sx * sw
        nb, b, n = qw.shape
        qx = np.concatenate([qx, np.zeros((qx.shape[0], nb * b - qx.shape[1]), qx.dtype)], axis=1)
        qxb = qx.reshape(qx.shape[0], nb, b)
        acc = np.einsum("tbk,bkn->tbn", qxb, qw)                     # one integer sum per block
        q.stats["max_acc_linear"] = max(q.stats["max_acc_linear"], int(np.abs(acc).max()))
        return np.einsum("tbn,bn->tn", acc.astype(np.float64), sw[:, 0, :]) * sx

    # ---------------------------------------------------------------- pieces
    @staticmethod
    def layernorm(x, w, b, eps=1e-5):
        m = x.mean(-1, keepdims=True)
        v = ((x - m) ** 2).mean(-1, keepdims=True)
        return (x - m) / np.sqrt(v + eps) * w + b

    @staticmethod
    def gelu(x):
        return 0.5 * x * (1.0 + erf(x / np.sqrt(2.0)))

    def rope(self, x, pos):
        f = pos[:, None] * self.W["inv_freq"][None, :]               # [T, 32]
        cos, sin = np.cos(np.concatenate([f, f], -1)), np.sin(np.concatenate([f, f], -1))
        x1, x2 = x[..., :HD // 2], x[..., HD // 2:]
        return x * cos + np.concatenate([-x2, x1], -1) * sin

    def attention(self, xn, layer, q):
        T = xn.shape[0]
        qkv = self.linear(xn, f"l{layer}.wqkv", q).reshape(T, 3, H, HD)
        pos = np.arange(T, dtype=np.float32)
        Q = self.rope(qkv[:, 0].transpose(1, 0, 2), pos)             # [H, T, 64]
        K = self.rope(qkv[:, 1].transpose(1, 0, 2), pos)
        V = qkv[:, 2].transpose(1, 0, 2)
        ii, jj = np.meshgrid(np.arange(T), np.arange(T), indexing="ij")
        allowed = np.ones((T, T), bool) if layer in self.glob else (np.abs(ii - jj) <= WINDOW)
        out = np.zeros((H, T, HD))
        for h in range(H):
            if q is None:
                s = Q[h] @ K[h].T
            else:
                ab = q.attn_bits or q.a_bits
                qq, sq = quant_rows(Q[h], ab)
                qk, sk = quant_rows(K[h], ab)
                acc = qq @ qk.T
                q.stats["max_acc_attn"] = max(q.stats["max_acc_attn"], int(np.abs(acc).max()))
                s = acc * sq * sk.T
            s = np.where(allowed, s * 0.125, -np.inf)
            p = np.exp(s - s.max(-1, keepdims=True))
            p = p / p.sum(-1, keepdims=True)
            if q is None:
                out[h] = p @ V[h]
            else:
                # probabilities are 0..1: fixed scale, unsigned
                pmax = 2 ** ab - 1 if ab == 8 else _qmax(ab)
                qp = np.rint(p * pmax).astype(np.int64)
                qv, sv = quant_cols(V[h], ab)                        # one scale per value column
                acc = qp @ qv
                q.stats["max_acc_attn"] = max(q.stats["max_acc_attn"], int(np.abs(acc).max()))
                out[h] = acc * (1.0 / pmax) * sv
        o = out.transpose(1, 0, 2).reshape(T, D)
        return self.linear(o, f"l{layer}.wo", q)

    def embed(self, ids, q):
        e = self.W["emb"][ids]
        if q is None:
            return e
        qe, se = quant_rows(e, 8)                                    # table stored as int8, one scale per word
        return qe * se

    # ---------------------------------------------------------------- whole net
    def encoder(self, ids, q):
        x = self.layernorm(self.embed(ids, q), self.W["emb_norm.w"], self.W["emb_norm.b"])
        for l in range(7):
            xn = x if l == 0 else self.layernorm(x, self.W[f"l{l}.attn_norm.w"], self.W[f"l{l}.attn_norm.b"])
            x = x + self.attention(xn, l, q)
            xn = self.layernorm(x, self.W[f"l{l}.mlp_norm.w"], self.W[f"l{l}.mlp_norm.b"])
            hmid = self.linear(xn, f"l{l}.wi", q)
            x = x + self.linear(self.gelu(hmid[:, :FF]) * hmid[:, FF:], f"l{l}.wo2", q)
        x = self.layernorm(x, self.W["final_norm.w"], self.W["final_norm.b"])
        return x.mean(0)                                             # one request, every token is real

    def head(self, name, v, q):
        w, b = self.W[name + ".w"], self.W[name + ".b"]              # [out, in]
        return self.linear(v[None, :], name + ".w", q, w=w.T)[0] + b

    def trees_eval(self, feats):
        t = self.trees
        nodes = {}
        for i in range(len(t["nodes_nodeids"])):
            nodes[(t["nodes_treeids"][i], t["nodes_nodeids"][i])] = i
        leafw = {(tr, nd): w for tr, nd, w in zip(t["target_treeids"], t["target_nodeids"], t["target_weights"])}
        total = float(t["base_values"][0])
        for tr in sorted(set(t["nodes_treeids"])):
            nd = 0
            while True:
                i = nodes[(tr, nd)]
                if t["nodes_modes"][i] == "LEAF":
                    total += leafw[(tr, nd)]
                    break
                nd = t["nodes_truenodeids"][i] if feats[t["nodes_featureids"][i]] <= t["nodes_values"][i] \
                    else t["nodes_falsenodeids"][i]
        return total

    def forward(self, feed, q=None):
        ids = feed["input_ids"][0]
        tab = feed["tab"][0].astype(np.float64)
        h = self.encoder(ids, q)
        r = self.head("route_head", h, q)
        r = r - (np.log(np.exp(r - r.max()).sum()) + r.max())       # log-softmax
        ht = np.concatenate([h, tab])
        a_net = self.head("approve_head.3", self.gelu(self.head("approve_head.0", ht, q)), q)[0]
        g = self.head("grounded_head.3", self.gelu(self.head("grounded_head.0", ht, q)), q)[0]
        g += float(self.W["grounded_flag_w"]) * tab[int(self.W["flag_idx"])]
        g += float(self.W["grounded_scope_w"]) * tab[int(self.W["scope_idx"])]
        # the approve stage: 60 trees on the network's approve logit + stage_x (runs on the ARM host)
        a = self.trees_eval(np.concatenate([[a_net], feed["stage_x"][0].astype(np.float64)]).astype(np.float32))
        return r, a, g
