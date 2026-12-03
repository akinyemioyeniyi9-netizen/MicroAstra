#include "microastra.h"
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <vector>
int main() {
    constexpr uint32_t w = 1920, h = 1080;
    constexpr int frames = 8, repeats = 30, warmup = 3;
    std::vector<uint8_t> bytes(size_t(w) * h, 127);
    ma_frame_v1 frame{sizeof frame,    MA_ABI_VERSION,        w, h,
                      MA_FORMAT_GRAY8, MA_COLOUR_LINEAR_GRAY, w, bytes.size(),
                      bytes.data(),    MA_TIMESTAMP_UNKNOWN,  0};
    ma_summary_v1 summary{sizeof summary, MA_ABI_VERSION, 0, 0};
    ma_context *ctx = nullptr;
    if (ma_context_create(&ctx) != MA_OK) return 1;
    std::vector<double> ms;
    for (int rep = -warmup; rep < repeats; ++rep) {
        auto start = std::chrono::steady_clock::now();
        for (int i = 0; i < frames; ++i) {
            if (ma_reference_summary(ctx, &frame, &summary) != MA_OK ||
                summary.pixel_count != uint64_t(w) * h || summary.intensity_sum != uint64_t(w) * h * 127) {
                ma_context_destroy(ctx);
                return 2;
            }
        }
        auto end = std::chrono::steady_clock::now();
        if (rep >= 0) ms.push_back(std::chrono::duration<double, std::milli>(end - start).count());
    }
    ma_context_destroy(ctx);
    std::sort(ms.begin(), ms.end());
    printf(
        "Host-only synthetic CPU summary: %ux%u, %d repeated frames, %d trials, p50_ms=%.3f, p95_ms=%.3f, "
        "input_bytes=%zu\n",
        w, h, frames, repeats, (ms[14] + ms[15]) / 2, ms[28], bytes.size());
    puts("Not reconstruction, camera performance, device thermal/energy or GPU/AI evidence.");
    return 0;
}
