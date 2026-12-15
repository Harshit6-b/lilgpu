# decoder

The A32 word is classified before any data processing fallback. A per-warp uop count and remaining-register bitmap serialize instructions that write more than one register. Output controls default to no write. `d_we` advances the PC only on the last uop; `hold_set` marks a possible write to r15. Undefined words halt that warp.

Verification: `tb/decoder` checks 47 directed uops, including two interleaved warps. The current test is directed; it does not establish complete A32 coverage. The compiled programs provide integrated decoder checks.
