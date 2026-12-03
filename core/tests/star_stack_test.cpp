// B23 contract test: star detection, rigid star alignment and stacking on synthetic star fields, and angular
// separation from pinhole intrinsics. Synthetic only; no optical or astrometric claim.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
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

struct Truth {
    double x, y, amp, sigma;
};

std::vector<Truth> field(Rng &rng, int n, double w, double h) {
    std::vector<Truth> stars;
    for (int i = 0; i < n; ++i)
        stars.push_back({20 + rng.next() * (w - 40), 20 + rng.next() * (h - 40), 40 + rng.next() * 180,
                         1.0 + rng.next() * 0.6});
    return stars;
}

// Renders the field seen by a camera whose frame maps to the reference by x_ref = R(a) x + t, i.e. a star at
// reference position p appears at R(-a)(p - t). Noise: uniform +-noise.
std::vector<uint8_t> render(const std::vector<Truth> &stars, int w, int h, double a_deg, double tx, double ty,
                            double noise, Rng &rng) {
    const double a = a_deg * 3.14159265358979323846 / 180, c = std::cos(a), s = std::sin(a);
    std::vector<double> img(static_cast<size_t>(w) * h, 30.0);
    for (const auto &t : stars) {
        const double px = t.x - tx, py = t.y - ty;
        const double x = c * px + s * py, y = -s * px + c * py;
        for (int j = -6; j <= 6; ++j)
            for (int i = -6; i <= 6; ++i) {
                const int xi = static_cast<int>(std::lround(x)) + i,
                          yi = static_cast<int>(std::lround(y)) + j;
                if (xi < 0 || yi < 0 || xi >= w || yi >= h) continue;
                const double dx = xi - x, dy = yi - y;
                img[static_cast<size_t>(yi) * w + xi] +=
                    t.amp * std::exp(-(dx * dx + dy * dy) / (2 * t.sigma * t.sigma));
            }
    }
    std::vector<uint8_t> out(img.size());
    for (size_t k = 0; k < img.size(); ++k) {
        const double v = img[k] + (noise > 0 ? (rng.next() * 2 - 1) * noise : 0);
        out[k] = static_cast<uint8_t>(std::clamp(std::lround(v), 0L, 255L));
    }
    return out;
}

ma_frame_v1 frame(const std::vector<uint8_t> &p, int w, int h) {
    return {sizeof(ma_frame_v1),
            MA_ABI_VERSION,
            static_cast<uint32_t>(w),
            static_cast<uint32_t>(h),
            MA_FORMAT_GRAY8,
            MA_COLOUR_LINEAR_GRAY,
            static_cast<size_t>(w),
            p.size(),
            p.data(),
            MA_TIMESTAMP_UNKNOWN,
            0};
}

void detection(ma_context *ctx) {
    Rng rng{11};
    const int w = 240, h = 200;
    auto truth = field(rng, 25, w, h);
    auto px = render(truth, w, h, 0, 0, 0, 0, rng);
    const ma_frame_v1 f = frame(px, w, h);
    std::vector<ma_star_v1> stars(64);
    ma_star_list_v1 info{sizeof(info), MA_ABI_VERSION};
    check(ma_detect_stars_gray8(ctx, &f, stars.data(), 64, &info) == MA_OK, "detect ok");
    int found = 0;
    double worst = 0;
    for (const auto &t : truth) {
        // Ignore stars blended with a neighbour.
        bool isolated = true;
        for (const auto &u : truth)
            if (&u != &t && std::hypot(u.x - t.x, u.y - t.y) < 8) isolated = false;
        if (!isolated) continue;
        double best = 1e9;
        for (uint32_t i = 0; i < info.stars_written; ++i)
            best = std::min(best, std::hypot(stars[i].x - t.x, stars[i].y - t.y));
        if (best < 1) {
            ++found;
            worst = std::max(worst, best);
        }
    }
    std::printf("detection: %u stars, %d isolated matched, worst centroid error %.3f px\n", info.stars_total,
                found, worst);
    check(found >= 18, "most isolated stars detected");
    check(worst < 0.15, "centroids within 0.15 px");
    for (uint32_t i = 1; i < info.stars_written; ++i)
        check(stars[i - 1].flux >= stars[i].flux, "brightest first");

    std::vector<uint8_t> flat(static_cast<size_t>(w) * h, 90);
    const ma_frame_v1 ff = frame(flat, w, h);
    check(ma_detect_stars_gray8(ctx, &ff, stars.data(), 64, &info) == MA_AMBIGUOUS && info.stars_total == 0,
          "flat: no stars");
    check(ma_detect_stars_gray8(ctx, &ff, nullptr, 4, &info) == MA_INVALID_ARGUMENT,
          "null output with capacity");
}

void stacking(ma_context *ctx) {
    Rng rng{23};
    const int w = 320, h = 240;
    auto truth = field(rng, 60, w, h);
    const double angles[] = {0, 0.8, -1.5, 2.6, -2.9, 1.2};
    const double shifts[][2] = {{0, 0}, {6.3, -4.1}, {-12.7, 8.4}, {20.2, 3.3}, {-4.6, -18.9}, {14.1, 15.5}};
    const int n = 6;
    std::vector<std::vector<uint8_t>> px;
    for (int i = 0; i < n; ++i)
        px.push_back(render(truth, w, h, angles[i], shifts[i][0], shifts[i][1], 12, rng));
    // Reference must be the frame with the most stars; give frame 0 no special status by checking what the
    // engine picked.
    std::vector<ma_frame_v1> frames;
    for (auto &p : px)
        frames.push_back(frame(p, w, h));
    std::vector<const ma_frame_v1 *> ptrs;
    for (auto &f : frames)
        ptrs.push_back(&f);
    std::vector<uint8_t> out(static_cast<size_t>(w) * h);
    ma_star_stack_v1 info{sizeof(info), MA_ABI_VERSION};
    check(ma_star_stack_gray8(ctx, ptrs.data(), n, out.data(), out.size(), &info) == MA_OK, "stack ok");
    check(info.aligned_mask == (1u << n) - 1, "all frames aligned");
    // Recovered transform composed against the reference's own transform must match truth.
    const uint32_t r = info.reference_frame;
    double worst_px = 0, worst_deg = 0;
    for (int i = 0; i < n; ++i) {
        // Truth: frame i point q maps to world as R(a_i) q + t_i; reference maps world -> frame r by inverse.
        const double ai = angles[i] * M_PI / 180, ar = angles[r] * M_PI / 180;
        const double a = info.angle_deg[i] * M_PI / 180;
        for (double qx : {40.0, 280.0})
            for (double qy : {40.0, 200.0}) {
                const double wx = std::cos(ai) * qx - std::sin(ai) * qy + shifts[i][0];
                const double wy = std::sin(ai) * qx + std::cos(ai) * qy + shifts[i][1];
                const double rx = std::cos(ar) * (wx - shifts[r][0]) + std::sin(ar) * (wy - shifts[r][1]);
                const double ry = -std::sin(ar) * (wx - shifts[r][0]) + std::cos(ar) * (wy - shifts[r][1]);
                const double ex = std::cos(a) * qx - std::sin(a) * qy + info.dx[i];
                const double ey = std::sin(a) * qx + std::cos(a) * qy + info.dy[i];
                if (i != static_cast<int>(r)) worst_px = std::max(worst_px, std::hypot(ex - rx, ey - ry));
            }
        if (i != static_cast<int>(r))
            worst_deg = std::max(worst_deg, std::fabs(info.angle_deg[i] - (angles[i] - angles[r])));
    }
    std::printf("stacking: reference %u, worst transform error %.3f px, %.4f deg, min coverage %u\n", r,
                worst_px, worst_deg, info.min_coverage);
    check(worst_px < 0.25, "transform within 0.25 px over the frame");
    check(worst_deg < 0.05, "rotation within 0.05 deg");
    // Noise: compare against a noiseless render at the reference geometry, where all frames overlap.
    Rng quiet{1};
    auto clean = render(truth, w, h, angles[r], shifts[r][0], shifts[r][1], 0, quiet);
    double e_stack = 0, e_single = 0;
    int m = 0;
    for (int y = 60; y < h - 60; ++y)
        for (int x = 60; x < w - 60; ++x) {
            const size_t k = static_cast<size_t>(y) * w + x;
            e_stack += std::pow(out[k] - clean[k], 2);
            e_single += std::pow(px[r][k] - clean[k], 2);
            ++m;
        }
    e_stack = std::sqrt(e_stack / m);
    e_single = std::sqrt(e_single / m);
    std::printf("stacking: rms error %.2f stacked vs %.2f single\n", e_stack, e_single);
    check(e_stack < 0.6 * e_single, "stack reduces error");

    // A frame of a different field is left out; the rest still stack.
    Rng other{99};
    auto stray = render(field(other, 60, w, h), w, h, 0, 0, 0, 12, other);
    frames[n - 1] = frame(stray, w, h);
    check(ma_star_stack_gray8(ctx, ptrs.data(), n, out.data(), out.size(), &info) == MA_OK,
          "stray frame tolerated");
    check(!(info.aligned_mask & (1u << (n - 1))) && __builtin_popcount(info.aligned_mask) == n - 1,
          "stray frame excluded");

    // Too few stars anywhere: abstain.
    std::vector<uint8_t> flat(static_cast<size_t>(w) * h, 60);
    std::vector<ma_frame_v1> flats(3, frame(flat, w, h));
    const ma_frame_v1 *fp[] = {&flats[0], &flats[1], &flats[2]};
    check(ma_star_stack_gray8(ctx, fp, 3, out.data(), out.size(), &info) == MA_AMBIGUOUS,
          "flat frames abstain");
    // Arguments.
    check(ma_star_stack_gray8(ctx, fp, 1, out.data(), out.size(), &info) == MA_INVALID_ARGUMENT,
          "one frame refused");
    check(ma_star_stack_gray8(ctx, fp, 3, out.data(), out.size() - 1, &info) == MA_BUFFER_TOO_SMALL,
          "small output");
    check(ma_star_stack_gray8(ctx, fp, 3, const_cast<uint8_t *>(flat.data()), out.size(), &info) ==
              MA_INVALID_ARGUMENT,
          "output aliasing input");
    ma_context *cancelled = nullptr;
    check(ma_context_create(&cancelled) == MA_OK, "second context");
    ma_context_cancel(cancelled);
    check(ma_star_stack_gray8(cancelled, ptrs.data(), n, out.data(), out.size(), &info) == MA_CANCELLED,
          "cancelled");
    ma_context_destroy(cancelled);
}

void angles() {
    ma_intrinsics_v1 k{sizeof(k), MA_ABI_VERSION, 1000, 1000, 500, 400, 0.01};
    ma_angle_v1 a{sizeof(a), MA_ABI_VERSION};
    check(ma_angular_separation(&k, 500, 400, 1500, 400, 0, &a) == MA_OK, "angle ok");
    std::printf("angle: %.6f deg (expect 45)\n", a.angle_deg);
    check(std::fabs(a.angle_deg - 45) < 1e-9, "45 degrees on axis");
    check(ma_angular_separation(&k, 500, 400, 500, 400, 0.5, &a) == MA_OK && a.angle_deg == 0, "same point");
    // Small angle: 10 px apart near the centre is ~0.573 deg; 1 % focal uncertainty gives ~1 % angle
    // uncertainty.
    check(ma_angular_separation(&k, 495, 400, 505, 400, 0, &a) == MA_OK, "small angle ok");
    check(std::fabs(a.angle_deg - 2 * std::atan(5.0 / 1000) * 180 / M_PI) < 1e-9, "small angle value");
    check(std::fabs(a.angle_u_deg / a.angle_deg - 0.01) < 1e-4, "focal uncertainty propagates");
    k.focal_u_rel = 0;
    check(ma_angular_separation(&k, 495, 400, 505, 400, 0.5, &a) == MA_OK, "point uncertainty ok");
    const double expect = std::sqrt(2.0) * 0.5 / 1000 * 180 / M_PI;
    check(std::fabs(a.angle_u_deg - expect) / expect < 1e-3, "point uncertainty propagates");
    k.fx = 0;
    check(ma_angular_separation(&k, 0, 0, 1, 1, 0, &a) == MA_INVALID_ARGUMENT, "zero focal refused");
    k.fx = 1000;
    check(ma_angular_separation(&k, NAN, 0, 1, 1, 0, &a) == MA_INVALID_ARGUMENT, "nan refused");
    check(ma_angular_separation(nullptr, 0, 0, 1, 1, 0, &a) == MA_INVALID_ARGUMENT, "null intrinsics");
}

}  // namespace

int main() {
    ma_context *ctx = nullptr;
    if (ma_context_create(&ctx) != MA_OK) return 1;
    uint64_t flags = 0;
    check(ma_query_capabilities(MA_ABI_VERSION, &flags) == MA_OK && (flags & MA_CAP_STAR_STACK) != 0,
          "capability flag");
    detection(ctx);
    stacking(ctx);
    angles();
    ma_context_destroy(ctx);
    if (failures) {
        std::printf("%d failure(s)\n", failures);
        return 1;
    }
    std::printf("star_stack contract: pass\n");
    return 0;
}
