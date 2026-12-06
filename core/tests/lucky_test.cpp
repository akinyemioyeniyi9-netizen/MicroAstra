// B26 contract test: lucky imaging on a synthetic banded disc (a stand-in for a planet) blurred by different
// amounts per frame and shifted by known whole pixels. Synthetic only; no optical or atmospheric claim.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

#include "microastra.h"

namespace {

int failures = 0;
void check(bool ok, const char *what) {
    if (!ok) {
        std::printf("FAIL: %s\n", what);
        ++failures;
    }
}

struct Rng {
    uint64_t s;
    double next() {
        s = s * 6364136223846793005ULL + 1442695040888963407ULL;
        return static_cast<double>(s >> 11) / 9007199254740992.0;
    }
};

constexpr uint32_t W = 224, H = 192;

// Banded disc centred at (cx, cy), radius 30, then `blur` passes of a 3x3 box mean, then uniform noise.
std::vector<uint8_t> planet(int cx, int cy, int blur, double noise, Rng &rng) {
    std::vector<double> img(W * H, 12.0);
    for (uint32_t y = 0; y < H; ++y) {
        for (uint32_t x = 0; x < W; ++x) {
            const double dx = static_cast<double>(x) - cx, dy = static_cast<double>(y) - cy;
            if (dx * dx + dy * dy <= 900)
                img[y * W + x] = 150 + 60 * std::sin(dy * 0.55) + 20 * std::cos(dx * 0.3);
        }
    }
    for (int b = 0; b < blur; ++b) {
        std::vector<double> next(img);
        for (uint32_t y = 1; y + 1 < H; ++y)
            for (uint32_t x = 1; x + 1 < W; ++x) {
                double s = 0;
                for (int j = -1; j <= 1; ++j)
                    for (int i = -1; i <= 1; ++i)
                        s += img[(y + j) * W + x + i];
                next[y * W + x] = s / 9;
            }
        img.swap(next);
    }
    std::vector<uint8_t> out(W * H);
    for (size_t i = 0; i < out.size(); ++i) {
        const double v = img[i] + (rng.next() * 2 - 1) * noise;
        out[i] = static_cast<uint8_t>(std::lround(std::fmin(255, std::fmax(0, v))));
    }
    return out;
}

ma_frame_v1 view(const std::vector<uint8_t> &p, uint32_t w = W, uint32_t h = H) {
    return {sizeof(ma_frame_v1),
            MA_ABI_VERSION,
            w,
            h,
            MA_FORMAT_GRAY8,
            MA_COLOUR_LINEAR_GRAY,
            w,
            p.size(),
            p.data(),
            MA_TIMESTAMP_UNKNOWN,
            0};
}

ma_lucky_v1 fresh() {
    ma_lucky_v1 info{};
    info.struct_size = sizeof info;
    info.abi_version = MA_ABI_VERSION;
    return info;
}

void lucky(ma_context *ctx) {
    const int blur[12] = {3, 0, 2, 4, 1, 0, 3, 2, 4, 1, 3, 2};
    Rng rng{26};
    std::vector<std::vector<uint8_t>> pix;
    int sx[12], sy[12];
    for (int i = 0; i < 12; ++i) {
        sx[i] = static_cast<int>(std::lround(rng.next() * 48 - 24));
        sy[i] = static_cast<int>(std::lround(rng.next() * 36 - 18));
        pix.push_back(planet(112 + sx[i], 96 + sy[i], blur[i], 6, rng));
    }
    std::vector<ma_frame_v1> views;
    for (auto &p : pix)
        views.push_back(view(p));
    std::vector<const ma_frame_v1 *> ptrs;
    for (auto &v : views)
        ptrs.push_back(&v);
    const uint32_t ow = W - 2 * MA_LUCKY_MARGIN, oh = H - 2 * MA_LUCKY_MARGIN;
    std::vector<uint8_t> out(ow * oh);
    ma_lucky_v1 info = fresh();
    check(ma_lucky_stack_gray8(ctx, ptrs.data(), 12, 25, out.data(), out.size(), &info) == MA_OK,
          "lucky stack ok");
    check(info.width == ow && info.height == oh && info.frame_count == 12, "geometry");
    check(blur[info.reference_frame] == 0, "reference is a sharp frame");
    check((info.selected_mask & (1u << 1)) && (info.selected_mask & (1u << 5)), "both sharp frames selected");
    int selected = 0;
    for (int i = 0; i < 12; ++i) {
        if (!(info.selected_mask & (1u << i))) continue;
        ++selected;
        check(blur[i] <= 1, "only the sharpest share selected");
    }
    check(selected == 3, "25 % of 12 frames is 3");
    check(info.stacked_mask == info.selected_mask, "every selected frame aligned");
    const int r = static_cast<int>(info.reference_frame);
    for (int i = 0; i < 12; ++i) {
        if (!(info.stacked_mask & (1u << i))) continue;
        check(info.dx[i] == sx[i] - sx[r] && info.dy[i] == sy[i] - sy[r], "shift recovered exactly");
    }
    for (int i = 0; i < 12; ++i)
        for (int j = 0; j < 12; ++j)
            if (blur[i] + 1 < blur[j])
                check(info.sharpness[i] > info.sharpness[j], "sharper frames score higher");
    check(info.reference_noise > 2 && info.stack_noise < 0.8 * info.reference_noise, "stack lowers noise");

    // A 44 px drift is found; a 70 px drift is beyond the search and is left out, not misaligned.
    {
        Rng r2{44};
        std::vector<uint8_t> a = planet(80, 96, 0, 5, r2), b = planet(124, 96, 0, 5, r2),
                             c = planet(150, 96, 1, 5, r2);
        ma_frame_v1 va = view(a), vb = view(b), vc = view(c);
        const ma_frame_v1 *seq[3] = {&va, &vb, &vc};
        info = fresh();
        check(ma_lucky_stack_gray8(ctx, seq, 3, 100, out.data(), out.size(), &info) == MA_OK, "drift ok");
        check(info.reference_frame != 2 && (info.stacked_mask & 3u) == 3u, "44 px drift aligned");
        check(info.dx[1 - info.reference_frame] == (info.reference_frame == 0 ? 44 : -44),
              "44 px drift measured");
        check(!(info.stacked_mask & 4u) || info.dx[2] == 150 - (info.reference_frame == 0 ? 80 : 124),
              "a far frame is either left out or correctly placed");
        const ma_frame_v1 *far[2] = {&va, &vc};
        info = fresh();
        check(ma_lucky_stack_gray8(ctx, far, 2, 100, out.data(), out.size(), &info) == MA_AMBIGUOUS,
              "70 px left out");
    }

    // Keeping every frame aligns them all.
    info = fresh();
    check(ma_lucky_stack_gray8(ctx, ptrs.data(), 12, 100, out.data(), out.size(), &info) == MA_OK &&
              info.stacked_mask == 0xFFFu,
          "keep 100 % aligns all");

    // Brightness alone does not change the score (a dimmer copy, so nothing saturates).
    std::vector<uint8_t> bright(pix[2]);
    for (auto &v : bright)
        v = static_cast<uint8_t>(v * 7 / 10);
    ma_frame_v1 b = view(bright);
    const ma_frame_v1 *pair[2] = {&views[2], &b};
    info = fresh();
    check(ma_lucky_stack_gray8(ctx, pair, 2, 100, out.data(), out.size(), &info) == MA_OK, "pair ok");
    check(std::fabs(info.sharpness[1] / info.sharpness[0] - 1) < 0.1, "score is brightness normalised");
}

void abstain_and_reject(ma_context *ctx) {
    std::vector<uint8_t> flat(W * H, 90);
    ma_frame_v1 f = view(flat);
    const ma_frame_v1 *two[2] = {&f, &f};
    const uint32_t ow = W - 2 * MA_LUCKY_MARGIN, oh = H - 2 * MA_LUCKY_MARGIN;
    std::vector<uint8_t> out(ow * oh, 7);
    ma_lucky_v1 info = fresh();
    check(ma_lucky_stack_gray8(ctx, two, 2, 100, out.data(), out.size(), &info) == MA_AMBIGUOUS,
          "flat abstains");
    check(out[0] == 7, "abstention writes no image");

    Rng rng{7};
    std::vector<uint8_t> p = planet(112, 96, 0, 4, rng);
    ma_frame_v1 v = view(p);
    const ma_frame_v1 *mixed[2] = {&v, &f};
    info = fresh();
    check(ma_lucky_stack_gray8(ctx, mixed, 2, 100, out.data(), out.size(), &info) == MA_AMBIGUOUS &&
              info.stacked_mask == 1u && info.reference_frame == 0,
          "featureless frame left out");

    const ma_frame_v1 *one[1] = {&v};
    info = fresh();
    check(ma_lucky_stack_gray8(ctx, one, 1, 100, out.data(), out.size(), &info) == MA_INVALID_ARGUMENT,
          "one frame");
    const ma_frame_v1 *vv[2] = {&v, &v};
    check(ma_lucky_stack_gray8(ctx, vv, 2, 9, out.data(), out.size(), &info) == MA_INVALID_ARGUMENT,
          "keep < 10");
    check(ma_lucky_stack_gray8(ctx, vv, 2, 101, out.data(), out.size(), &info) == MA_INVALID_ARGUMENT,
          "keep > 100");
    check(ma_lucky_stack_gray8(ctx, vv, 2, 50, out.data(), out.size() - 1, &info) == MA_BUFFER_TOO_SMALL,
          "buffer");
    check(ma_lucky_stack_gray8(ctx, vv, 2, 50, p.data(), p.size(), &info) == MA_INVALID_ARGUMENT, "overlap");
    std::vector<uint8_t> small(90 * 90, 1);
    ma_frame_v1 s = view(small, 90, 90);
    const ma_frame_v1 *tiny[2] = {&s, &s};
    check(ma_lucky_stack_gray8(ctx, tiny, 2, 50, out.data(), out.size(), &info) == MA_INVALID_ARGUMENT,
          "too small");
    std::vector<uint8_t> other(W * (H - 2), 1);
    ma_frame_v1 o = view(other, W, H - 2);
    const ma_frame_v1 *mismatch[2] = {&v, &o};
    check(ma_lucky_stack_gray8(ctx, mismatch, 2, 50, out.data(), out.size(), &info) == MA_INVALID_ARGUMENT,
          "geometry mismatch");
    ma_lucky_v1 bad = fresh();
    bad.abi_version = 99;
    check(ma_lucky_stack_gray8(ctx, vv, 2, 50, out.data(), out.size(), &bad) == MA_INVALID_ARGUMENT, "abi");
    ma_context_cancel(ctx);
    info = fresh();
    check(ma_lucky_stack_gray8(ctx, vv, 2, 50, out.data(), out.size(), &info) == MA_CANCELLED, "cancel");
}

}  // namespace

int main() {
    ma_context *ctx = nullptr;
    if (ma_context_create(&ctx) != MA_OK) return 1;
    uint64_t flags = 0;
    check(ma_query_capabilities(MA_ABI_VERSION, &flags) == MA_OK && (flags & MA_CAP_LUCKY_STACK) != 0,
          "capability flag");
    lucky(ctx);
    abstain_and_reject(ctx);
    ma_context_destroy(ctx);
    if (failures) {
        std::printf("%d failure(s)\n", failures);
        return 1;
    }
    std::printf("lucky contract: pass\n");
    return 0;
}
