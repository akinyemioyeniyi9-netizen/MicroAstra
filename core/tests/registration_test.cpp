// B19 behaviour tests for integer-translation registration and aligned mean stacking.
// Cross-checked against the Python oracle in validation/b18/test_engine_parity.py.
#include <cstdio>
#include <cstdint>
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

// Deterministic textured phantom (xorshift noise plus a checker pattern); not optics.
std::vector<uint8_t> phantom(uint32_t w, uint32_t h, uint32_t seed) {
    std::vector<uint8_t> img(static_cast<size_t>(w) * h);
    uint32_t state = seed * 2654435761u + 1u;
    for (uint32_t y = 0; y < h; ++y)
        for (uint32_t x = 0; x < w; ++x) {
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            const uint32_t checker = ((x / 5 + y / 7) % 2) * 120u;
            img[static_cast<size_t>(y) * w + x] = static_cast<uint8_t>(40u + checker + state % 60u);
        }
    return img;
}

// moving(x, y) = reference(x - dx, y - dy); zero fill outside, as in imaging.shifted.
std::vector<uint8_t> shifted(const std::vector<uint8_t> &src, uint32_t w, uint32_t h, int dx, int dy) {
    std::vector<uint8_t> out(src.size(), 0);
    for (int y = 0; y < static_cast<int>(h); ++y)
        for (int x = 0; x < static_cast<int>(w); ++x) {
            const int sx = x - dx, sy = y - dy;
            if (sx >= 0 && sy >= 0 && sx < static_cast<int>(w) && sy < static_cast<int>(h))
                out[static_cast<size_t>(y) * w + x] = src[static_cast<size_t>(sy) * w + sx];
        }
    return out;
}

ma_frame_v1 frame(const std::vector<uint8_t> &px, uint32_t w, uint32_t h) {
    return ma_frame_v1{sizeof(ma_frame_v1), MA_ABI_VERSION,        w, h,
                       MA_FORMAT_GRAY8,     MA_COLOUR_LINEAR_GRAY, w, px.size(),
                       px.data(),           MA_TIMESTAMP_UNKNOWN,  0};
}

// Non-periodic texture at several scales (blurred noise plus fine noise), so a 4x reduction keeps
// structure without aliasing the way a short-period checker would. Not optics.
std::vector<uint8_t> blotches(uint32_t w, uint32_t h, uint32_t seed) {
    std::vector<uint8_t> noise(static_cast<size_t>(w) * h);
    uint32_t state = seed * 2654435761u + 1u;
    for (auto &v : noise) {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        v = static_cast<uint8_t>(state % 200u);
    }
    std::vector<uint32_t> blur(noise.size());
    const int r = 4;
    for (int y = 0; y < static_cast<int>(h); ++y)
        for (int x = 0; x < static_cast<int>(w); ++x) {
            uint32_t sum = 0, n = 0;
            for (int j = -r; j <= r; ++j)
                for (int i = -r; i <= r; ++i) {
                    const int sx = x + i, sy = y + j;
                    if (sx < 0 || sy < 0 || sx >= static_cast<int>(w) || sy >= static_cast<int>(h)) continue;
                    sum += noise[static_cast<size_t>(sy) * w + sx];
                    ++n;
                }
            blur[static_cast<size_t>(y) * w + x] = sum / n;
        }
    std::vector<uint8_t> out(noise.size());
    for (size_t k = 0; k < out.size(); ++k) {
        const int v = (static_cast<int>(blur[k]) - 100) * 8 + 128 + (noise[k] % 16) - 8;
        out[k] = static_cast<uint8_t>(v < 0 ? 0 : v > 255 ? 255 : v);
    }
    return out;
}

}  // namespace

int main() {
    ma_context *ctx = nullptr;
    CHECK(ma_context_create(&ctx) == MA_OK);
    const uint32_t w = 40, h = 32;
    const auto ref = phantom(w, h, 7);
    const auto ref_frame = frame(ref, w, h);
    ma_registration_v1 out{sizeof out, MA_ABI_VERSION, 0, 0, 0, 0, 0};

    // Every shift inside the search radius is recovered exactly; the identity costs zero.
    for (int dy = -3; dy <= 3; ++dy)
        for (int dx = -3; dx <= 3; ++dx) {
            const auto mov = shifted(ref, w, h, dx, dy);
            const auto mov_frame = frame(mov, w, h);
            CHECK(ma_register_translation_gray8(ctx, &ref_frame, &mov_frame, 3, &out) == MA_OK);
            // moving(x+dx, y+dy) matches reference(x, y)
            CHECK(out.dx == dx && out.dy == dy);
            CHECK(out.best_sse == 0 && out.second_sse > 0);
            CHECK(out.support_pixels == static_cast<uint64_t>(w - 6) * (h - 6));
        }

    // A shift beyond the radius is not reported as a confident in-range answer of zero cost.
    {
        const auto mov = shifted(ref, w, h, 4, 0);
        const auto mov_frame = frame(mov, w, h);
        const ma_status s = ma_register_translation_gray8(ctx, &ref_frame, &mov_frame, 3, &out);
        CHECK(s == MA_OK || s == MA_AMBIGUOUS);
        CHECK(out.best_sse > 0);
    }

    // A flat image has no texture: every shift costs the same, so the result is ambiguous.
    {
        const std::vector<uint8_t> flat(static_cast<size_t>(w) * h, 128);
        const auto flat_frame = frame(flat, w, h);
        CHECK(ma_register_translation_gray8(ctx, &flat_frame, &flat_frame, 2, &out) == MA_AMBIGUOUS);
        CHECK(out.dx == 0 && out.dy == 0 && out.best_sse == 0 && out.second_sse == 0);
    }

    // Argument validation fails closed and resets outputs.
    {
        const auto mov_frame = frame(ref, w, h);
        CHECK(ma_register_translation_gray8(ctx, &ref_frame, &mov_frame, 0, &out) == MA_INVALID_ARGUMENT);
        CHECK(ma_register_translation_gray8(ctx, &ref_frame, &mov_frame, 5, &out) == MA_INVALID_ARGUMENT);
        CHECK(ma_register_translation_gray8(nullptr, &ref_frame, &mov_frame, 2, &out) == MA_INVALID_ARGUMENT);
        CHECK(ma_register_translation_gray8(ctx, &ref_frame, &mov_frame, 2, nullptr) == MA_INVALID_ARGUMENT);
        ma_registration_v1 bad{sizeof bad, 2, 9, 9, 9, 9, 9};
        CHECK(ma_register_translation_gray8(ctx, &ref_frame, &mov_frame, 2, &bad) == MA_INVALID_ARGUMENT);
        auto other = frame(ref, w - 1, h);
        other.row_stride_bytes = w;
        CHECK(ma_register_translation_gray8(ctx, &ref_frame, &other, 2, &out) == MA_INVALID_ARGUMENT);
        CHECK(out.dx == 0 && out.best_sse == 0);
        const std::vector<uint8_t> tiny(36, 1);
        const auto tiny_frame = frame(tiny, 6, 6);
        CHECK(ma_register_translation_gray8(ctx, &tiny_frame, &tiny_frame, 2, &out) == MA_INVALID_ARGUMENT);
    }

    // Aligned stack: identical content under known shifts stacks back to the reference interior.
    {
        const auto a = shifted(ref, w, h, 1, -2);
        const auto b = shifted(ref, w, h, -2, 1);
        const auto fa = frame(a, w, h), fb = frame(b, w, h);
        const ma_frame_v1 *frames[] = {&ref_frame, &fa, &fb};
        const uint32_t r = 3, ow = w - 2 * r, oh = h - 2 * r;
        std::vector<uint8_t> stacked(static_cast<size_t>(ow) * oh, 0);
        ma_stack_v1 info{};
        info.struct_size = sizeof info;
        info.abi_version = MA_ABI_VERSION;
        CHECK(ma_aligned_stack_gray8(ctx, frames, 3, r, stacked.data(), stacked.size(), &info) == MA_OK);
        CHECK(info.frame_count == 3 && info.width == ow && info.height == oh);
        CHECK(info.dx[0] == 0 && info.dy[0] == 0 && info.dx[1] == 1 && info.dy[1] == -2);
        CHECK(info.dx[2] == -2 && info.dy[2] == 1);
        for (uint32_t y = 0; y < oh; ++y)
            for (uint32_t x = 0; x < ow; ++x)
                CHECK(stacked[static_cast<size_t>(y) * ow + x] ==
                      ref[static_cast<size_t>(y + r) * w + x + r]);

        // Mean rounds half up: (10 + 11) / 2 -> 11.
        std::vector<uint8_t> p(static_cast<size_t>(w) * h), q(static_cast<size_t>(w) * h);
        for (size_t i = 0; i < p.size(); ++i) {
            p[i] = ref[i];
            q[i] = static_cast<uint8_t>(ref[i] == 255 ? 255 : ref[i] + 1);
        }
        const auto fp = frame(p, w, h), fq = frame(q, w, h);
        const ma_frame_v1 *pair[] = {&fp, &fq};
        CHECK(ma_aligned_stack_gray8(ctx, pair, 2, r, stacked.data(), stacked.size(), &info) == MA_OK);
        CHECK(stacked[0] == static_cast<uint8_t>((2 * (p[r * w + r] + q[r * w + r]) + 2) / 4));

        // Buffer too small, bad counts, ambiguous frame and overlapping output are rejected.
        CHECK(ma_aligned_stack_gray8(ctx, frames, 3, r, stacked.data(), stacked.size() - 1, &info) ==
              MA_BUFFER_TOO_SMALL);
        CHECK(ma_aligned_stack_gray8(ctx, frames, 1, r, stacked.data(), stacked.size(), &info) ==
              MA_INVALID_ARGUMENT);
        CHECK(ma_aligned_stack_gray8(ctx, frames, 9, r, stacked.data(), stacked.size(), &info) ==
              MA_INVALID_ARGUMENT);
        const std::vector<uint8_t> flat(static_cast<size_t>(w) * h, 90);
        const auto ff = frame(flat, w, h);
        const ma_frame_v1 *flats[] = {&ff, &ff};
        CHECK(ma_aligned_stack_gray8(ctx, flats, 2, r, stacked.data(), stacked.size(), &info) ==
              MA_AMBIGUOUS);
        CHECK(info.failed_frame == 1);
        std::vector<uint8_t> shared = ref;
        const auto fs = frame(shared, w, h);
        const ma_frame_v1 *overlap[] = {&fs, &fa};
        CHECK(ma_aligned_stack_gray8(ctx, overlap, 2, r, shared.data(), shared.size(), &info) ==
              MA_INVALID_ARGUMENT);
    }

    // Burst stack: shifts beyond the single-level radius are found coarse-to-fine.
    {
        const uint32_t bw = 128, bh = 112;
        const auto base = blotches(bw, bh, 19);
        const int applied[][2] = {{0, 0}, {9, -6}, {-13, 10}, {16, 15}, {-3, -18}};
        std::vector<std::vector<uint8_t>> px;
        for (const auto &a : applied)
            px.push_back(shifted(base, bw, bh, a[0], a[1]));
        std::vector<ma_frame_v1> fr;
        for (const auto &p : px)
            fr.push_back(frame(p, bw, bh));
        std::vector<const ma_frame_v1 *> ptrs;
        for (const auto &f : fr)
            ptrs.push_back(&f);
        const uint32_t ow = bw - 2 * MA_BURST_BORDER, oh = bh - 2 * MA_BURST_BORDER;
        std::vector<uint8_t> stacked(static_cast<size_t>(ow) * oh, 0);
        ma_burst_v1 info{};
        info.struct_size = sizeof info;
        info.abi_version = MA_ABI_VERSION;
        const ma_status bs = ma_burst_stack_gray8(ctx, ptrs.data(), 5, stacked.data(), stacked.size(), &info);
        if (bs != MA_OK) std::fprintf(stderr, "burst status %u frame %u\n", bs, info.failed_frame);
        CHECK(bs == MA_OK);
        CHECK(info.frame_count == 5 && info.width == ow && info.height == oh);
        for (int i = 0; i < 5; ++i) {
            CHECK(info.dx[i] == applied[i][0] && info.dy[i] == applied[i][1]);
            CHECK(info.coarse_dx[i] % 4 == 0 && info.coarse_dy[i] % 4 == 0);
        }
        // Identical content under the recovered shifts stacks back to the reference interior.
        for (uint32_t y = 0; y < oh; ++y)
            for (uint32_t x = 0; x < ow; ++x)
                CHECK(stacked[static_cast<size_t>(y) * ow + x] ==
                      base[static_cast<size_t>(y + MA_BURST_BORDER) * bw + x + MA_BURST_BORDER]);

        // Too small, too few frames, small buffer and bad output struct are rejected.
        CHECK(ma_burst_stack_gray8(ctx, ptrs.data(), 5, stacked.data(), stacked.size() - 1, &info) ==
              MA_BUFFER_TOO_SMALL);
        CHECK(ma_burst_stack_gray8(ctx, ptrs.data(), 1, stacked.data(), stacked.size(), &info) ==
              MA_INVALID_ARGUMENT);
        CHECK(info.frame_count == 0 && info.dx[1] == 0);
        const std::vector<uint8_t> small(static_cast<size_t>(60) * 60, 7);
        const auto fsmall = frame(small, 60, 60);
        const ma_frame_v1 *smalls[] = {&fsmall, &fsmall};
        CHECK(ma_burst_stack_gray8(ctx, smalls, 2, stacked.data(), stacked.size(), &info) ==
              MA_INVALID_ARGUMENT);
        ma_burst_v1 bad{};
        bad.struct_size = sizeof bad;
        bad.abi_version = 2;
        CHECK(ma_burst_stack_gray8(ctx, ptrs.data(), 2, stacked.data(), stacked.size(), &bad) ==
              MA_INVALID_ARGUMENT);

        // A featureless burst cannot be aligned: reported, never silently stacked.
        const std::vector<uint8_t> flat(static_cast<size_t>(bw) * bh, 128);
        const auto ff = frame(flat, bw, bh);
        const ma_frame_v1 *flats[] = {&ff, &ff, &ff};
        CHECK(ma_burst_stack_gray8(ctx, flats, 3, stacked.data(), stacked.size(), &info) == MA_AMBIGUOUS);
        CHECK(info.failed_frame == 1 && info.frame_count == 0);

        // Output overlapping an input is rejected.
        std::vector<uint8_t> shared = base;
        const auto fs = frame(shared, bw, bh);
        const ma_frame_v1 *overlap[] = {&fs, &fr[1]};
        CHECK(ma_burst_stack_gray8(ctx, overlap, 2, shared.data(), shared.size(), &info) ==
              MA_INVALID_ARGUMENT);
    }

    // Cancellation is honoured before any work and leaves outputs reset.
    {
        const auto mov_frame = frame(ref, w, h);
        ma_context_cancel(ctx);
        CHECK(ma_register_translation_gray8(ctx, &ref_frame, &mov_frame, 2, &out) == MA_CANCELLED);
        CHECK(out.dx == 0 && out.support_pixels == 0);
    }
    ma_context_destroy(ctx);
    std::puts("Registration and aligned stacking behaviour checks passed (synthetic only)");
    return 0;
}
