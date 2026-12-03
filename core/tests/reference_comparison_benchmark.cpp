#include "microastra.h"
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <vector>
#include <cstdint>
#include <cmath>
#include <limits>
int main() {
    constexpr uint32_t w = 1920, h = 1080;
    constexpr size_t n = size_t(w) * h;
    constexpr int trials = 30, warmups = 3;
    ma_context *ctx = nullptr;
    if (ma_context_create(&ctx) != MA_OK) return 1;
    // Public synthetic byte-domain test only: ramp, two-level step, and seeded pseudo-random field.
    for (int scene = 0; scene < 3; ++scene) {
        std::vector<uint8_t> truth(n), observed(n);
        uint32_t rng = 42u;
        uint64_t abs_sum = 0, sq_sum = 0, changed = 0, zero_a = 0, full_a = 0, zero_b = 0, full_b = 0;
        for (size_t i = 0; i < n; ++i) {
            rng = rng * 1664525u + 1013904223u;
            const unsigned v = scene == 0   ? unsigned(i % 256)
                               : scene == 1 ? (i % w < w / 2 ? 64u : 192u)
                                            : (rng >> 24);
            truth[i] = uint8_t(v);
            const int delta = int(i % 7) - 3;
            observed[i] = uint8_t(std::clamp(int(v) + delta, 0, 255));
            const int diff = int(truth[i]) - int(observed[i]);
            abs_sum += uint64_t(std::abs(diff));
            sq_sum += uint64_t(diff * diff);
            changed += diff != 0;
            zero_a += truth[i] == 0;
            full_a += truth[i] == 255;
            zero_b += observed[i] == 0;
            full_b += observed[i] == 255;
        }
        ma_frame_v1 a{sizeof a,
                      1,
                      w,
                      h,
                      MA_FORMAT_GRAY8,
                      MA_COLOUR_LINEAR_GRAY,
                      w,
                      n,
                      truth.data(),
                      MA_TIMESTAMP_UNKNOWN,
                      0};
        ma_frame_v1 b = a;
        b.data = observed.data();
        ma_comparison_v1 o{sizeof o, 1, 0, 0, 0, 0, 0, 0, 0, 0};
        std::vector<double> ms;
        for (int t = -warmups; t < trials; ++t) {
            const auto begin = std::chrono::steady_clock::now();
            const auto rc = ma_compare_gray8(ctx, &a, &b, &o);
            const auto end = std::chrono::steady_clock::now();
            if (rc != MA_OK || o.pixel_count != n || o.absolute_error_sum != abs_sum ||
                o.squared_error_sum != sq_sum || o.changed_pixels != changed || o.first_zero != zero_a ||
                o.first_full != full_a || o.second_zero != zero_b || o.second_full != full_b) {
                ma_context_destroy(ctx);
                return 2;
            }
            if (t >= 0) ms.push_back(std::chrono::duration<double, std::milli>(end - begin).count());
        }
        std::sort(ms.begin(), ms.end());
        std::printf(
            "REFERENCE scene=%d %ux%u trials=%d p50_ms=%.4f p95_ms=%.4f paired_bytes=%zu MAE=%.8f MSE=%.8f "
            "changed=%llu exact_scalar_agreement=yes\n",
            scene, w, h, trials, (ms[14] + ms[15]) / 2, ms[28], 2 * n, double(abs_sum) / n,
            double(sq_sum) / n, (unsigned long long)changed);
        if (ma_compare_gray8(ctx, &a, &a, &o) != MA_OK || o.changed_pixels != 0 || o.squared_error_sum != 0) {
            ma_context_destroy(ctx);
            return 3;
        }
    }
    ma_context_destroy(ctx);
    puts(
        "Synthetic CPU byte comparison only. No optical improvement, reconstruction, registration, camera or "
        "GPU evidence.");
}
