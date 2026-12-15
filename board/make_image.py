"""Convert lane test binaries into the words the A9 writes to lane RAM."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
for name, prefix in (("t01_add", "T01"), ("t07_fp", "T07"), ("t09_fp_c", "T09")):
    binary = root / f"sw/lane_tests/{name}.bin"
    out = root / f"board/sw/{prefix.lower()}_image.h"
    data = binary.read_bytes()
    data += bytes((-len(data)) % 4)
    words = [int.from_bytes(data[i:i + 4], "little") for i in range(0, len(data), 4)]
    out.write_text(
        f"/* Generated from sw/lane_tests/{name}.bin; do not edit. */\n"
        f"#define {prefix}_WORD_COUNT {len(words)}u\n"
        f"static const unsigned {prefix.lower()}_words[{prefix}_WORD_COUNT] = {{\n"
        + "".join(f"    0x{word:08x}u,\n" for word in words)
        + "};\n"
    )
    print(out)
