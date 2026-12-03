// Deterministic host byte-domain conformance, not physical or optical performance.
#include "microastra.h"
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>
#include <random>
#include <numeric>
#include <algorithm>
#define CHECK(x)                                                         \
    do {                                                                 \
        if (!(x)) {                                                      \
            std::fprintf(stderr, "Failure line %d: %s\n", __LINE__, #x); \
            return 1;                                                    \
        }                                                                \
    } while (0)
int main() {
    ma_context *ctx = nullptr;
    CHECK(ma_context_create(&ctx) == MA_OK && ctx);
    std::mt19937 rng(20261201u);
    constexpr unsigned cases = 256;
    for (unsigned n = 0; n < cases; ++n) {
        const uint32_t w = 1 + rng() % 129, h = 1 + rng() % 97;
        const size_t sa = w + rng() % 19, sb = w + rng() % 23;
        const size_t size = static_cast<size_t>(w) * h;
        std::vector<uint8_t> a((h - 1) * sa + w, 0xA5), b((h - 1) * sb + w, 0x5A), flatA(size), flatB(size);
        for (size_t i = 0; i < size; ++i) {
            flatA[i] = static_cast<uint8_t>(rng() % 256);
            flatB[i] = n % 4 == 0 ? flatA[i] : static_cast<uint8_t>(rng() % 256);
            a[(i / w) * sa + i % w] = flatA[i];
            b[(i / w) * sb + i % w] = flatB[i];
        }
        const auto savedA = a, savedB = b;
        const ma_frame_v1 af = {
            sizeof(ma_frame_v1),  1, w, h, MA_FORMAT_GRAY8, MA_COLOUR_LINEAR_GRAY, sa, a.size(), a.data(),
            MA_TIMESTAMP_UNKNOWN, 0};
        const ma_frame_v1 bf = {
            sizeof(ma_frame_v1),  1, w, h, MA_FORMAT_GRAY8, MA_COLOUR_LINEAR_GRAY, sb, b.size(), b.data(),
            MA_TIMESTAMP_UNKNOWN, 0};
        ma_summary_v1 sum{sizeof(sum), 1, 0, 0};
        CHECK(ma_reference_summary(ctx, &af, &sum) == MA_OK);
        CHECK(sum.pixel_count == size &&
              sum.intensity_sum == std::accumulate(flatA.begin(), flatA.end(), uint64_t{0}));
        ma_comparison_v1 out{sizeof(out), 1, 0, 0, 0, 0, 0, 0, 0, 0};
        CHECK(ma_compare_gray8(ctx, &af, &bf, &out) == MA_OK);
        std::vector<unsigned> diffs(size);
        std::transform(flatA.begin(), flatA.end(), flatB.begin(), diffs.begin(),
                       [](int x, int y) { return static_cast<unsigned>(std::abs(x - y)); });
        const auto absSum = std::accumulate(diffs.begin(), diffs.end(), uint64_t{0});
        const auto squareSum = std::inner_product(diffs.begin(), diffs.end(), diffs.begin(), uint64_t{0});
        CHECK(out.pixel_count == size && out.absolute_error_sum == absSum &&
              out.squared_error_sum == squareSum);
        CHECK(out.changed_pixels == static_cast<uint64_t>(std::count_if(diffs.begin(), diffs.end(),
                                                                        [](unsigned v) { return v != 0; })));
        CHECK(out.first_zero == static_cast<uint64_t>(std::count(flatA.begin(), flatA.end(), 0)) &&
              out.first_full == static_cast<uint64_t>(std::count(flatA.begin(), flatA.end(), 255)));
        CHECK(out.second_zero == static_cast<uint64_t>(std::count(flatB.begin(), flatB.end(), 0)) &&
              out.second_full == static_cast<uint64_t>(std::count(flatB.begin(), flatB.end(), 255)));
        CHECK(a == savedA && b == savedB);
        auto shortFrame = bf;
        shortFrame.buffer_size_bytes -= 1;
        CHECK(ma_compare_gray8(ctx, &af, &shortFrame, &out) == MA_BUFFER_TOO_SMALL);
        CHECK(out.pixel_count == 0 && out.absolute_error_sum == 0 && out.squared_error_sum == 0 &&
              out.changed_pixels == 0 && out.first_zero == 0 && out.first_full == 0 && out.second_zero == 0 &&
              out.second_full == 0);
    }
    ma_context_destroy(ctx);
    std::printf(
        "Host conformance: %u/%u deterministic padded GRAY8 cases passed (64 identity, 192 paired random); "
        "independent flattened byte-domain oracle and short-buffer reset. No physical validation.\n",
        cases, cases);
    return 0;
}
