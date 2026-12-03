// B22 behaviour tests for counting resolved objects on synthetic scenes: separated discs on an
// unevenly lit, noisy background; touching pairs; sub-resolution dots; and featureless or random
// images that must make the engine abstain. Synthetic, not optics, not specimens.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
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

uint32_t next(uint32_t &s) {
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    return s;
}

struct Disc {
    double x, y, r;
};

// Dark discs (soft edge) on a background brightening left to right, with uniform noise.
std::vector<uint8_t> render(uint32_t w, uint32_t h, const std::vector<Disc> &discs, int noise, uint32_t seed,
                            bool bright = false) {
    std::vector<uint8_t> img(static_cast<size_t>(w) * h);
    uint32_t s = seed;
    for (uint32_t y = 0; y < h; ++y)
        for (uint32_t x = 0; x < w; ++x) {
            double v = 150 + 60.0 * x / w;
            double cover = 0;
            for (const auto &d : discs) {
                const double dist = std::hypot(x - d.x, y - d.y);
                cover = std::max(cover, std::clamp(d.r + 0.5 - dist, 0.0, 1.0));
            }
            v += (bright ? 70 : -90) * cover;
            if (noise) v += static_cast<int>(next(s) % (2 * noise + 1)) - noise;
            img[static_cast<size_t>(y) * w + x] = static_cast<uint8_t>(std::clamp(std::lround(v), 0L, 255L));
        }
    return img;
}

ma_frame_v1 frame(const std::vector<uint8_t> &px, uint32_t w, uint32_t h) {
    return ma_frame_v1{sizeof(ma_frame_v1), MA_ABI_VERSION,        w, h,
                       MA_FORMAT_GRAY8,     MA_COLOUR_LINEAR_GRAY, w, px.size(),
                       px.data(),           MA_TIMESTAMP_UNKNOWN,  0};
}

ma_count_v1 empty_info() {
    ma_count_v1 i{};
    i.struct_size = sizeof i;
    i.abi_version = MA_ABI_VERSION;
    return i;
}

struct Context {
    ma_context *ctx = nullptr;
    Context() { ma_context_create(&ctx); }
    ~Context() { ma_context_destroy(ctx); }
};

// Non-overlapping discs on a jittered grid, at least `gap` pixels apart and away from the edge.
std::vector<Disc> grid_discs(uint32_t w, uint32_t h, uint32_t step, uint32_t seed) {
    std::vector<Disc> d;
    uint32_t s = seed;
    for (uint32_t y = step; y + step / 2 < h; y += step)
        for (uint32_t x = step; x + step / 2 < w; x += step)
            d.push_back({x + static_cast<double>(next(s) % 7) - 3, y + static_cast<double>(next(s) % 7) - 3,
                         5 + static_cast<double>(next(s) % 4)});
    return d;
}

}  // namespace

int main() {
    Context c;
    CHECK(c.ctx);
    const uint32_t w = 320, h = 240;
    std::vector<ma_object_v1> objects(512);

    // Separated discs: exact count, every centroid within 0.5 px of the true centre.
    {
        const auto discs = grid_discs(w, h, 32, 3);
        const auto img = render(w, h, discs, 10, 11);
        const auto f = frame(img, w, h);
        auto info = empty_info();
        CHECK(ma_count_objects_gray8(c.ctx, &f, MA_COUNT_POLARITY_AUTO, 12, objects.data(), 512, &info) ==
              MA_OK);
        std::printf("separated: counted %u of %zu, unresolved %u, edge %u, eta %.2f\n", info.counted,
                    discs.size(), info.unresolved, info.edge, info.separability);
        CHECK(info.counted == discs.size());
        CHECK(info.count_low == info.counted && info.count_high == info.counted);
        CHECK(info.clumps == 0 && info.polarity == MA_COUNT_POLARITY_DARK);
        for (const auto &d : discs) {
            bool found = false;
            for (uint32_t i = 0; i < info.objects_written; ++i)
                if ((objects[i].flags & MA_OBJECT_COUNTED) &&
                    std::hypot(objects[i].cx - d.x, objects[i].cy - d.y) < 0.5)
                    found = true;
            CHECK(found);
        }
    }

    // Bright objects on a dark field are found with automatic polarity.
    {
        const auto discs = grid_discs(w, h, 40, 5);
        std::vector<uint8_t> img = render(w, h, discs, 6, 12, true);
        for (auto &v : img)
            v = static_cast<uint8_t>(v / 2);
        const auto f = frame(img, w, h);
        auto info = empty_info();
        CHECK(ma_count_objects_gray8(c.ctx, &f, MA_COUNT_POLARITY_AUTO, 12, objects.data(), 512, &info) ==
              MA_OK);
        CHECK(info.polarity == MA_COUNT_POLARITY_BRIGHT && info.counted == discs.size());
    }

    // Two touching pairs among separated discs: flagged as clumps, range covers the truth.
    {
        auto discs = grid_discs(w, h, 40, 7);
        discs.push_back({60, 60, 6});
        discs.push_back({71, 60, 6});
        discs.erase(std::remove_if(discs.begin(), discs.end() - 2,
                                   [](const Disc &d) { return std::hypot(d.x - 65, d.y - 60) < 25; }),
                    discs.end() - 2);
        const size_t truth = discs.size();
        const auto img = render(w, h, discs, 6, 13);
        const auto f = frame(img, w, h);
        auto info = empty_info();
        CHECK(ma_count_objects_gray8(c.ctx, &f, MA_COUNT_POLARITY_DARK, 12, objects.data(), 512, &info) ==
              MA_OK);
        CHECK(info.clumps == 1);
        CHECK(info.count_low == truth - 1 && info.count_high == truth);
    }

    // Objects partly outside the frame are not counted.
    {
        std::vector<Disc> discs = grid_discs(w, h, 40, 9);
        discs.push_back({2, 120, 7});
        const auto img = render(w, h, discs, 6, 14);
        const auto f = frame(img, w, h);
        auto info = empty_info();
        CHECK(ma_count_objects_gray8(c.ctx, &f, MA_COUNT_POLARITY_DARK, 12, objects.data(), 512, &info) ==
              MA_OK);
        CHECK(info.counted == discs.size() - 1 && info.edge == 1);
    }

    // Mostly sub-resolution dots: abstain rather than count.
    {
        std::vector<Disc> discs;
        uint32_t s = 4;
        for (int i = 0; i < 60; ++i)
            discs.push_back({20.0 + next(s) % 280, 20.0 + next(s) % 200, 1.0});
        discs.push_back({160, 120, 7});
        const auto img = render(w, h, discs, 0, 15);
        const auto f = frame(img, w, h);
        auto info = empty_info();
        CHECK(ma_count_objects_gray8(c.ctx, &f, MA_COUNT_POLARITY_DARK, 12, objects.data(), 512, &info) ==
              MA_AMBIGUOUS);
        CHECK(info.unresolved > info.counted);
    }

    // Featureless and random images: abstain.
    {
        std::vector<uint8_t> flat(static_cast<size_t>(w) * h, 140);
        auto f = frame(flat, w, h);
        auto info = empty_info();
        CHECK(ma_count_objects_gray8(c.ctx, &f, MA_COUNT_POLARITY_AUTO, 12, nullptr, 0, &info) ==
              MA_AMBIGUOUS);
        std::vector<uint8_t> noise(static_cast<size_t>(w) * h);
        uint32_t s = 77;
        for (auto &v : noise)
            v = static_cast<uint8_t>(next(s));
        f = frame(noise, w, h);
        CHECK(ma_count_objects_gray8(c.ctx, &f, MA_COUNT_POLARITY_AUTO, 12, nullptr, 0, &info) ==
              MA_AMBIGUOUS);
    }

    // Arguments and cancellation.
    {
        const auto img = render(w, h, grid_discs(w, h, 40, 1), 0, 1);
        const auto f = frame(img, w, h);
        auto info = empty_info();
        CHECK(ma_count_objects_gray8(c.ctx, &f, 3, 12, nullptr, 0, &info) == MA_INVALID_ARGUMENT);
        CHECK(ma_count_objects_gray8(c.ctx, &f, 0, 0, nullptr, 0, &info) == MA_INVALID_ARGUMENT);
        CHECK(ma_count_objects_gray8(c.ctx, &f, 0, 12, nullptr, 5, &info) == MA_INVALID_ARGUMENT);
        CHECK(ma_count_objects_gray8(c.ctx, &f, 0, 12, nullptr, 0, nullptr) == MA_INVALID_ARGUMENT);
        CHECK(ma_count_objects_gray8(c.ctx, &f, 0, 12, objects.data(), 3, &info) == MA_OK);
        CHECK(info.objects_written == 3 && info.objects_total > 3);
        Context cancelled;
        ma_context_cancel(cancelled.ctx);
        CHECK(ma_count_objects_gray8(cancelled.ctx, &f, 0, 12, nullptr, 0, &info) == MA_CANCELLED);
    }
    std::puts("counting_contract: all checks passed");
    return 0;
}
