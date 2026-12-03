// B21 behaviour tests for focus stacking on a synthetic focus sweep: a textured scene whose regions
// are in focus in different frames (Gaussian defocus growing with distance from the in-focus frame),
// with per-frame translation and noise. Synthetic, not optics.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

#include "microastra.h"

#define CHECK(x)                                                    \
    do {                                                            \
        if (!(x)) {                                                 \
            std::fprintf(stderr, "Failure %d: %s\n", __LINE__, #x); \
            return 1;                                               \
        }                                                           \
    } while (0)

namespace {

using Image = std::vector<double>;

uint32_t next(uint32_t &s) {
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    return s;
}

Image blur(const Image &in, uint32_t w, uint32_t h, double sigma);

// Non-periodic texture at several scales (blurred noise plus fine noise). Not optics.
Image texture(uint32_t w, uint32_t h, uint32_t seed) {
    Image coarse(static_cast<size_t>(w) * h), fine(coarse.size());
    uint32_t s = seed * 2654435761u + 1u;
    for (auto &v : coarse)
        v = static_cast<double>(next(s) % 256);
    for (auto &v : fine)
        v = static_cast<double>(next(s) % 81) - 40;
    coarse = blur(coarse, w, h, 3.0);
    Image img(coarse.size());
    for (size_t i = 0; i < img.size(); ++i)
        img[i] = 128 + 3.0 * (coarse[i] - 128) + fine[i];
    return img;
}

Image blur(const Image &in, uint32_t w, uint32_t h, double sigma) {
    if (sigma <= 0) return in;
    const int r = static_cast<int>(std::ceil(3 * sigma));
    std::vector<double> k(2 * r + 1);
    double sum = 0;
    for (int i = -r; i <= r; ++i)
        sum += k[i + r] = std::exp(-0.5 * i * i / (sigma * sigma));
    for (auto &v : k)
        v /= sum;
    Image tmp(in.size()), out(in.size());
    for (uint32_t y = 0; y < h; ++y)
        for (uint32_t x = 0; x < w; ++x) {
            double a = 0;
            for (int i = -r; i <= r; ++i)
                a += k[i + r] *
                     in[static_cast<size_t>(y) * w + std::clamp<int>(static_cast<int>(x) + i, 0, w - 1)];
            tmp[static_cast<size_t>(y) * w + x] = a;
        }
    for (uint32_t y = 0; y < h; ++y)
        for (uint32_t x = 0; x < w; ++x) {
            double a = 0;
            for (int i = -r; i <= r; ++i)
                a += k[i + r] *
                     tmp[static_cast<size_t>(std::clamp<int>(static_cast<int>(y) + i, 0, h - 1)) * w + x];
            out[static_cast<size_t>(y) * w + x] = a;
        }
    return out;
}

// In-focus frame index for each scene pixel: three vertical bands.
int depth(uint32_t x, uint32_t w) {
    return x < w / 3 ? 0 : (x < 2 * w / 3 ? 2 : 4);
}

ma_frame_v1 frame(const std::vector<uint8_t> &px, uint32_t w, uint32_t h) {
    return ma_frame_v1{sizeof(ma_frame_v1), MA_ABI_VERSION,        w, h,
                       MA_FORMAT_GRAY8,     MA_COLOUR_LINEAR_GRAY, w, px.size(),
                       px.data(),           MA_TIMESTAMP_UNKNOWN,  0};
}

struct Context {
    ma_context *ctx = nullptr;
    Context() { ma_context_create(&ctx); }
    ~Context() { ma_context_destroy(ctx); }
};

ma_focus_stack_v1 empty_info() {
    ma_focus_stack_v1 i{};
    i.struct_size = sizeof i;
    i.abi_version = MA_ABI_VERSION;
    return i;
}

}  // namespace

int main() {
    Context c;
    CHECK(c.ctx);
    const uint32_t w = 240, h = 160, count = 5;
    const Image scene = texture(w + 40, h + 40, 21);
    const uint32_t sw = w + 40, sh = h + 40;
    std::vector<Image> blurred;
    for (int d = 0; d < static_cast<int>(count); ++d)
        blurred.push_back(blur(scene, sw, sh, 1.6 * d));
    const int shifts[count][2] = {{0, 0}, {3, -2}, {-5, 4}, {9, 1}, {-2, -7}};
    std::vector<std::vector<uint8_t>> frames(count, std::vector<uint8_t>(static_cast<size_t>(w) * h));
    uint32_t noise = 99;
    for (uint32_t i = 0; i < count; ++i)
        for (uint32_t y = 0; y < h; ++y)
            for (uint32_t x = 0; x < w; ++x) {
                // frame_i(x, y) = scene(x - dx_i + 20, y - dy_i + 20) at defocus |depth - i|.
                const uint32_t sx = static_cast<uint32_t>(static_cast<int>(x) - shifts[i][0] + 20);
                const uint32_t sy = static_cast<uint32_t>(static_cast<int>(y) - shifts[i][1] + 20);
                const int d = std::abs(depth(sx, sw) - static_cast<int>(i));
                double v =
                    blurred[d][static_cast<size_t>(sy) * sw + sx] + static_cast<double>(next(noise) % 7) - 3;
                frames[i][static_cast<size_t>(y) * w + x] =
                    static_cast<uint8_t>(std::clamp(std::lround(v), 0L, 255L));
            }
    std::vector<ma_frame_v1> views;
    for (auto &f : frames)
        views.push_back(frame(f, w, h));
    std::vector<const ma_frame_v1 *> ptrs;
    for (auto &v : views)
        ptrs.push_back(&v);

    const uint32_t ow = w - 2 * MA_FOCUS_BORDER, oh = h - 2 * MA_FOCUS_BORDER;
    std::vector<uint8_t> out(static_cast<size_t>(ow) * oh), index(out.size());
    auto info = empty_info();
    CHECK(ma_focus_stack_gray8(c.ctx, ptrs.data(), count, out.data(), index.data(), out.size(), &info) ==
          MA_OK);
    CHECK(info.width == ow && info.height == oh && info.frame_count == count);
    // Every frame is aligned back to the reference: relative shifts recovered exactly.
    const uint32_t ref = info.reference_frame;
    CHECK(info.unaligned_mask == 0);
    for (uint32_t i = 0; i < count; ++i) {
        CHECK(info.dx[i] == shifts[i][0] - shifts[ref][0]);
        CHECK(info.dy[i] == shifts[i][1] - shifts[ref][1]);
    }
    // The chosen frame matches the in-focus frame away from band edges.
    uint64_t checked = 0, correct = 0;
    double err_stack = 0, err_ref = 0;
    for (uint32_t y = 0; y < oh; ++y)
        for (uint32_t x = 0; x < ow; ++x) {
            // Output (x, y) corresponds to reference frame (x+20, y+20) -> scene coordinates.
            const uint32_t sx =
                static_cast<uint32_t>(static_cast<int>(x + MA_FOCUS_BORDER) - shifts[ref][0] + 20);
            const uint32_t sy =
                static_cast<uint32_t>(static_cast<int>(y + MA_FOCUS_BORDER) - shifts[ref][1] + 20);
            const double truth = scene[static_cast<size_t>(sy) * sw + sx];
            err_stack += std::fabs(out[static_cast<size_t>(y) * ow + x] - truth);
            err_ref += std::fabs(
                frames[ref][static_cast<size_t>(y + MA_FOCUS_BORDER) * w + x + MA_FOCUS_BORDER] - truth);
            const int edge = std::min(std::abs(static_cast<int>(sx) - static_cast<int>(sw / 3)),
                                      std::abs(static_cast<int>(sx) - static_cast<int>(2 * sw / 3)));
            if (edge < 10) continue;
            ++checked;
            if (index[static_cast<size_t>(y) * ow + x] == depth(sx, sw)) ++correct;
        }
    std::printf("focus index correct %llu/%llu, mean abs error stack %.2f vs reference frame %.2f\n",
                static_cast<unsigned long long>(correct), static_cast<unsigned long long>(checked),
                err_stack / out.size(), err_ref / out.size());
    CHECK(correct * 100 >= checked * 95);
    CHECK(err_stack < 0.6 * err_ref);
    CHECK(info.undetermined_pixels == 0);

    // Featureless frames: nothing determined, output equals the reference frame.
    {
        std::vector<uint8_t> flat(static_cast<size_t>(w) * h, 77);
        const auto f = frame(flat, w, h);
        const ma_frame_v1 *two[2] = {&f, &f};
        auto i2 = empty_info();
        CHECK(ma_focus_stack_gray8(c.ctx, two, 2, out.data(), index.data(), out.size(), &i2) == MA_OK);
        CHECK(i2.undetermined_pixels == out.size());
        CHECK(std::all_of(index.begin(), index.end(), [](uint8_t v) { return v == MA_FOCUS_UNDETERMINED; }));
        CHECK(std::all_of(out.begin(), out.end(), [](uint8_t v) { return v == 77; }));
        CHECK(i2.unaligned_mask == 2);
    }

    // Arguments, buffer size, overlap and cancellation.
    {
        auto i3 = empty_info();
        CHECK(ma_focus_stack_gray8(c.ctx, ptrs.data(), 1, out.data(), nullptr, out.size(), &i3) ==
              MA_INVALID_ARGUMENT);
        CHECK(ma_focus_stack_gray8(c.ctx, ptrs.data(), count, out.data(), nullptr, out.size() - 1, &i3) ==
              MA_BUFFER_TOO_SMALL);
        CHECK(ma_focus_stack_gray8(c.ctx, ptrs.data(), count, out.data(), out.data(), out.size(), &i3) ==
              MA_INVALID_ARGUMENT);
        CHECK(ma_focus_stack_gray8(c.ctx, ptrs.data(), count, frames[0].data(), nullptr, frames[0].size(),
                                   &i3) == MA_INVALID_ARGUMENT);
        std::vector<uint8_t> small(64 * 64, 1);
        const auto sf = frame(small, 64, 64);
        const ma_frame_v1 *two[2] = {&sf, &sf};
        CHECK(ma_focus_stack_gray8(c.ctx, two, 2, out.data(), nullptr, out.size(), &i3) ==
              MA_INVALID_ARGUMENT);
        Context cancelled;
        ma_context_cancel(cancelled.ctx);
        CHECK(ma_focus_stack_gray8(cancelled.ctx, ptrs.data(), count, out.data(), nullptr, out.size(), &i3) ==
              MA_CANCELLED);
        i3.abi_version = 9;
        CHECK(ma_focus_stack_gray8(c.ctx, ptrs.data(), count, out.data(), nullptr, out.size(), &i3) ==
              MA_INVALID_ARGUMENT);
    }
    std::puts("focus_stack_contract: all checks passed");
    return 0;
}
