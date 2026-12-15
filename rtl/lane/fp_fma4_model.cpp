#include <cmath>
#include <cstdint>
#include <cstring>

extern "C" int fp32_fma_bits(int a_bits, int b_bits, int c_bits) {
    uint32_t ai = static_cast<uint32_t>(a_bits);
    uint32_t bi = static_cast<uint32_t>(b_bits);
    uint32_t ci = static_cast<uint32_t>(c_bits);
    float a, b, c;
    std::memcpy(&a, &ai, sizeof(a));
    std::memcpy(&b, &bi, sizeof(b));
    std::memcpy(&c, &ci, sizeof(c));
    float value = std::fma(a, b, c);
    uint32_t bits;
    std::memcpy(&bits, &value, sizeof(bits));
    return static_cast<int>(bits);
}
