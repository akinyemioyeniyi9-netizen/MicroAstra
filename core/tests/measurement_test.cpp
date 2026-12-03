// B20 behaviour tests: scale calibration from a rendered periodic target, length propagation and
// scale-bar choice. Rendered targets are synthetic (analytic blurred lines plus noise), not optics.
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

constexpr double kPi = 3.14159265358979323846;

// Dark graduation lines of Gaussian profile (sigma) every `pitch` pixels along direction `phi`,
// on a background with a linear illumination gradient and uniform noise of +/- noise.
std::vector<uint8_t> ruler(uint32_t w, uint32_t h, double pitch, double phi_deg, double sigma, uint32_t noise,
                           uint32_t seed) {
    std::vector<uint8_t> img(static_cast<size_t>(w) * h);
    const double phi = phi_deg * kPi / 180, ux = std::cos(phi), uy = std::sin(phi);
    uint32_t state = seed * 2654435761u + 1u;
    for (uint32_t y = 0; y < h; ++y)
        for (uint32_t x = 0; x < w; ++x) {
            const double t = x * ux + y * uy + 3.3;
            const double k = std::round(t / pitch);
            const double d = t - k * pitch;
            double v = 170 + 40.0 * x / w - 110 * std::exp(-0.5 * d * d / (sigma * sigma));
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            if (noise) v += static_cast<double>(state % (2 * noise + 1)) - noise;
            img[static_cast<size_t>(y) * w + x] = static_cast<uint8_t>(std::clamp(std::lround(v), 0L, 255L));
        }
    return img;
}

ma_frame_v1 frame(const std::vector<uint8_t> &px, uint32_t w, uint32_t h) {
    return ma_frame_v1{sizeof(ma_frame_v1), MA_ABI_VERSION,        w, h,
                       MA_FORMAT_GRAY8,     MA_COLOUR_LINEAR_GRAY, w, px.size(),
                       px.data(),           MA_TIMESTAMP_UNKNOWN,  0};
}

ma_scale_request_v1 request(double x0, double y0, double x1, double y1, double pitch_um) {
    ma_scale_request_v1 r{};
    r.struct_size = sizeof r;
    r.abi_version = MA_ABI_VERSION;
    r.x0 = x0;
    r.y0 = y0;
    r.x1 = x1;
    r.y1 = y1;
    r.band_half_width = 4;
    r.pitch_um = pitch_um;
    r.pitch_u_um = 0;
    return r;
}

ma_scale_calibration_v1 empty_calibration() {
    ma_scale_calibration_v1 c{};
    c.struct_size = sizeof c;
    c.abi_version = MA_ABI_VERSION;
    return c;
}

struct Context {
    ma_context *ctx = nullptr;
    Context() { ma_context_create(&ctx); }
    ~Context() { ma_context_destroy(ctx); }
};

}  // namespace

int main() {
    Context c;
    CHECK(c.ctx);
    const uint32_t w = 320, h = 160;

    // Axis-aligned target, non-integer pitch, noisy.
    {
        const double pitch = 13.37;
        const auto img = ruler(w, h, pitch, 0, 1.4, 12, 1);
        const auto f = frame(img, w, h);
        auto r = request(20, 80, 300, 80, 1000);
        auto out = empty_calibration();
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_OK);
        CHECK(std::fabs(out.period_px - pitch) < 0.02);
        CHECK(out.period_u_px > 0 && out.period_u_px < 0.05);
        CHECK(std::fabs(out.period_px - pitch) <= 3 * out.period_u_px + 1e-3);
        CHECK(std::fabs(out.um_per_px - 1000 / pitch) < 0.2);
        CHECK(out.graduations >= 18);
        CHECK(std::fabs(out.angle_correction_deg) <= 1.5);
    }

    // Target rotated by 25 degrees, segment drawn 7 degrees off the perpendicular: tilt corrected.
    {
        const double pitch = 9.8;
        const auto img = ruler(w, h * 2, pitch, 25, 1.2, 8, 2);
        const auto f = frame(img, w, h * 2);
        const double a = (25 + 7) * kPi / 180;
        const double cx = 160, cy = 160, half = 120;
        auto r = request(cx - half * std::cos(a), cy - half * std::sin(a), cx + half * std::cos(a),
                         cy + half * std::sin(a), 100);
        auto out = empty_calibration();
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_OK);
        CHECK(std::fabs(out.angle_correction_deg + 7) < 1.5);
        CHECK(std::fabs(out.period_px - pitch) < 0.03);
    }

    // Pitch uncertainty of the target propagates into the scale.
    {
        const auto img = ruler(w, h, 12, 0, 1.3, 0, 3);
        const auto f = frame(img, w, h);
        auto r = request(10, 80, 310, 80, 1000);
        r.pitch_u_um = 10;  // 1 %
        auto out = empty_calibration();
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_OK);
        CHECK(out.um_per_px_u >= 0.01 * out.um_per_px * 0.99);
    }

    // Featureless or random input is refused rather than given a scale.
    {
        std::vector<uint8_t> flat(static_cast<size_t>(w) * h, 128);
        const auto f = frame(flat, w, h);
        auto r = request(20, 80, 300, 80, 1000);
        auto out = empty_calibration();
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_AMBIGUOUS);
        CHECK(out.um_per_px == 0);
        std::vector<uint8_t> noise(static_cast<size_t>(w) * h);
        uint32_t s = 7;
        for (auto &v : noise) {
            s ^= s << 13;
            s ^= s >> 17;
            s ^= s << 5;
            v = static_cast<uint8_t>(s);
        }
        const auto g = frame(noise, w, h);
        CHECK(ma_calibrate_scale_gray8(c.ctx, &g, &r, &out) == MA_AMBIGUOUS);
        CHECK(out.um_per_px == 0);
    }

    // Too few graduations in the segment.
    {
        const auto img = ruler(w, h, 30, 0, 2, 0, 4);
        const auto f = frame(img, w, h);
        auto r = request(100, 80, 190, 80, 1000);
        auto out = empty_calibration();
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_AMBIGUOUS);
    }

    // Argument validation.
    {
        const auto img = ruler(w, h, 12, 0, 1.3, 0, 5);
        const auto f = frame(img, w, h);
        auto out = empty_calibration();
        auto r = request(20, 80, 40, 80, 1000);  // too short
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_INVALID_ARGUMENT);
        r = request(-1, 80, 300, 80, 1000);  // outside the frame
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_INVALID_ARGUMENT);
        r = request(20, 80, 300, 80, 0);  // no pitch
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_INVALID_ARGUMENT);
        r = request(20, 80, 300, 80, NAN);
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_INVALID_ARGUMENT);
        r = request(20, 80, 300, 80, 1000);
        CHECK(ma_calibrate_scale_gray8(nullptr, &f, &r, &out) == MA_INVALID_ARGUMENT);
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, nullptr) == MA_INVALID_ARGUMENT);
        out.abi_version = 2;
        CHECK(ma_calibrate_scale_gray8(c.ctx, &f, &r, &out) == MA_INVALID_ARGUMENT);
    }

    // Cancellation.
    {
        Context cancelled;
        ma_context_cancel(cancelled.ctx);
        const auto img = ruler(w, h, 12, 0, 1.3, 0, 6);
        const auto f = frame(img, w, h);
        auto r = request(20, 80, 300, 80, 1000);
        auto out = empty_calibration();
        CHECK(ma_calibrate_scale_gray8(cancelled.ctx, &f, &r, &out) == MA_CANCELLED);
    }

    // Length propagation: u_L^2 = (d u_s)^2 + (s sqrt(2) u_p)^2.
    {
        auto cal = empty_calibration();
        cal.um_per_px = 2.0;
        cal.um_per_px_u = 0.01;
        ma_length_v1 len{sizeof len, MA_ABI_VERSION, 0, 0, 0};
        CHECK(ma_measure_length(&cal, 0, 0, 30, 40, 0.5, &len) == MA_OK);
        CHECK(std::fabs(len.length_px - 50) < 1e-12);
        CHECK(std::fabs(len.length_um - 100) < 1e-12);
        CHECK(std::fabs(len.length_u_um - std::hypot(0.5, 2.0 * std::sqrt(2.0) * 0.5)) < 1e-12);
        CHECK(ma_measure_length(&cal, 0, 0, 30, 40, -1, &len) == MA_INVALID_ARGUMENT);
        CHECK(len.length_um == 0);
        cal.um_per_px = 0;
        CHECK(ma_measure_length(&cal, 0, 0, 30, 40, 0.5, &len) == MA_INVALID_ARGUMENT);
        CHECK(ma_measure_length(nullptr, 0, 0, 30, 40, 0.5, &len) == MA_INVALID_ARGUMENT);
    }

    // Scale bar: largest 1/2/5 x 10^k not over the target fraction.
    {
        ma_scale_bar_v1 bar{sizeof bar, MA_ABI_VERSION, 0, 0};
        CHECK(ma_scale_bar(0.8, 1000, 0.25, &bar) == MA_OK);  // target 200 um
        CHECK(bar.length_um == 200 && std::fabs(bar.length_px - 250) < 1e-9);
        CHECK(ma_scale_bar(1.3, 1000, 0.25, &bar) == MA_OK);  // target 325 um -> 200
        CHECK(bar.length_um == 200);
        CHECK(ma_scale_bar(7.7, 4000, 0.2, &bar) == MA_OK);  // target 6160 um -> 5000
        CHECK(bar.length_um == 5000);
        CHECK(ma_scale_bar(0.013, 640, 0.3, &bar) == MA_OK);  // target 2.496 um -> 2
        CHECK(std::fabs(bar.length_um - 2) < 1e-12);
        CHECK(ma_scale_bar(0, 1000, 0.25, &bar) == MA_INVALID_ARGUMENT);
        CHECK(ma_scale_bar(1, 1000, 0.9, &bar) == MA_INVALID_ARGUMENT);
    }

    uint64_t flags = 0;
    CHECK(ma_query_capabilities(MA_ABI_VERSION, &flags) == MA_OK && (flags & MA_CAP_SCALE_CALIBRATION));
    std::puts("measurement_contract: all checks passed");
    return 0;
}
