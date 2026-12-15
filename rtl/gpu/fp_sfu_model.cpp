#include <cmath>
#include <cstdint>
#include <cstring>

extern "C" int fp32_sfu_bits(int op, int x_bits) {
    uint32_t bits = static_cast<uint32_t>(x_bits);
    float x;
    std::memcpy(&x, &bits, sizeof(x));
    float value;
    switch (op) {
        case 0: value = std::exp(x); break;
        case 1: value = 1.0f / x; break;
        case 2: value = 1.0f / std::sqrt(x); break;
        default: value = NAN; break;
    }
    std::memcpy(&bits, &value, sizeof(bits));
    return static_cast<int>(bits);
}
