// B20 microscope scale calibration from an imaged periodic target (ruler or stage micrometer),
// calibrated length measurement with propagated uncertainty, and scale-bar selection.
//
// The scale comes only from the image of a known-pitch target: the caller states the target pitch
// (a property of the physical target) and the engine measures how many pixels one pitch spans.
// Nothing is derived from zoom or entered by the user as a scale. Synthetic-tested only
// (core/tests/measurement_test.cpp, validation/b20); physical acceptance is pending device evidence.
#include "engine_internal.h"
#include "microastra.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kMinCorrelation = 0.3;  // band-averaged autocorrelation peak needed to accept periodicity
constexpr uint32_t kMinGraduations = 5;  // graduations needed for the position regression
constexpr double kMaxResidualFraction = 0.2;  // RMS regression residual, as a fraction of the period
constexpr int kAngleSteps = 12;               // search +/- kAngleSteps degrees around the drawn segment

double sample(const ma_frame_v1 *f, double x, double y) {
    // Bilinear interpolation with clamping at the frame edge.
    const double cx = std::clamp(x, 0.0, static_cast<double>(f->width - 1));
    const double cy = std::clamp(y, 0.0, static_cast<double>(f->height - 1));
    const uint32_t x0 = static_cast<uint32_t>(cx), y0 = static_cast<uint32_t>(cy);
    const uint32_t x1 = std::min(x0 + 1, f->width - 1), y1 = std::min(y0 + 1, f->height - 1);
    const double fx = cx - x0, fy = cy - y0;
    const uint8_t *r0 = f->data + static_cast<size_t>(y0) * f->row_stride_bytes;
    const uint8_t *r1 = f->data + static_cast<size_t>(y1) * f->row_stride_bytes;
    const double top = r0[x0] * (1 - fx) + r0[x1] * fx;
    const double bottom = r1[x0] * (1 - fx) + r1[x1] * fx;
    return top * (1 - fy) + bottom * fy;
}

// Band-averaged intensity profile along a line through (cx, cy) at angle theta, length n samples
// at 1-pixel spacing, averaged over perpendicular offsets -band..band.
std::vector<double> profile(const ma_frame_v1 *f, double cx, double cy, double theta, uint32_t n,
                            uint32_t band) {
    std::vector<double> p(n, 0.0);
    const double ux = std::cos(theta), uy = std::sin(theta);
    const double half = (n - 1) / 2.0;
    for (uint32_t i = 0; i < n; ++i) {
        const double t = i - half;
        double sum = 0;
        for (int k = -static_cast<int>(band); k <= static_cast<int>(band); ++k)
            sum += sample(f, cx + t * ux - k * uy, cy + t * uy + k * ux);
        p[i] = sum / (2 * band + 1);
    }
    // Remove the linear trend (uneven illumination) so the autocorrelation sees the graduations.
    double sx = 0, sy = 0, sxx = 0, sxy = 0;
    for (uint32_t i = 0; i < n; ++i) {
        sx += i;
        sy += p[i];
        sxx += static_cast<double>(i) * i;
        sxy += i * p[i];
    }
    const double denom = n * sxx - sx * sx;
    const double slope = denom != 0 ? (n * sxy - sx * sy) / denom : 0;
    const double icpt = (sy - slope * sx) / n;
    for (uint32_t i = 0; i < n; ++i)
        p[i] -= icpt + slope * i;
    return p;
}

struct Period {
    double lag = 0;          // sub-sample period estimate
    double correlation = 0;  // normalised autocorrelation at that lag
    bool ok = false;
};

// First dominant autocorrelation peak after the first zero crossing, refined parabolically.
Period autocorrelation_period(const std::vector<double> &p) {
    const size_t n = p.size();
    double energy = 0;
    for (double v : p)
        energy += v * v;
    Period out;
    if (energy <= 1e-9 * n) return out;
    const size_t max_lag = n / 3;
    std::vector<double> r(max_lag + 2, 0.0);
    for (size_t lag = 0; lag <= max_lag + 1 && lag < n; ++lag) {
        double s = 0;
        for (size_t i = 0; i + lag < n; ++i)
            s += p[i] * p[i + lag];
        // Unbiased normalisation so long lags are not penalised for having fewer terms.
        r[lag] = (s / static_cast<double>(n - lag)) / (energy / static_cast<double>(n));
    }
    size_t start = 1;
    while (start <= max_lag && r[start] > 0)
        ++start;
    if (start > max_lag) return out;
    size_t top = 0;
    for (size_t lag = start; lag <= max_lag; ++lag)
        if (top == 0 || r[lag] > r[top]) top = lag;
    if (top == 0) return out;
    // Multiples of the period correlate almost as well as the period itself; take the first local
    // maximum that reaches 80 % of the strongest peak, which is the fundamental.
    size_t best = top;
    for (size_t lag = start; lag < top; ++lag)
        if (r[lag] >= 0.8 * r[top] && r[lag] >= r[lag - 1] && r[lag] >= r[lag + 1]) {
            best = lag;
            break;
        }
    if (best < 2 || best >= max_lag) return out;
    const double a = r[best - 1], b = r[best], c = r[best + 1];
    const double d = a - 2 * b + c;
    const double offset = d < 0 ? 0.5 * (a - c) / d : 0.0;
    out.lag = best + std::clamp(offset, -0.5, 0.5);
    out.correlation = b;
    out.ok = b >= kMinCorrelation;
    return out;
}

struct Regression {
    double period = 0, period_u = 0, residual_rms = 0;
    uint32_t count = 0;
    bool ok = false;
};

// Locate each graduation as a sub-sample extremum near its expected position and fit position
// against graduation index. The slope is the period; its standard error is the statistical
// uncertainty of the period. Tries both polarities (dark or bright graduations).
Regression regress_graduations(const std::vector<double> &raw, double period) {
    const size_t n = raw.size();
    // Light Gaussian smoothing (sigma = period / 8) so single-pixel noise does not move the extrema.
    const double sigma = std::max(0.6, period / 8);
    const int half = static_cast<int>(std::ceil(3 * sigma));
    std::vector<double> kernel(2 * half + 1);
    double ksum = 0;
    for (int i = -half; i <= half; ++i)
        ksum += kernel[i + half] = std::exp(-0.5 * i * i / (sigma * sigma));
    std::vector<double> s(n, 0.0);
    for (size_t i = 0; i < n; ++i) {
        double acc = 0;
        for (int k = -half; k <= half; ++k) {
            const long j = std::clamp<long>(static_cast<long>(i) + k, 0, static_cast<long>(n) - 1);
            acc += kernel[k + half] * raw[static_cast<size_t>(j)];
        }
        s[i] = acc / ksum;
    }
    Regression best;
    for (int polarity : {1, -1}) {
        // Anchor: the strongest extremum in the first period.
        size_t anchor = 0;
        const size_t first = std::min(n, static_cast<size_t>(std::ceil(period)));
        for (size_t i = 1; i < first; ++i)
            if (polarity * s[i] > polarity * s[anchor]) anchor = i;
        std::vector<double> idx, pos;
        for (int m = 0;; ++m) {
            const double expected = anchor + m * period;
            const long lo = static_cast<long>(std::floor(expected - period / 2)) + 1;
            const long hi = static_cast<long>(std::ceil(expected + period / 2)) - 1;
            if (hi >= static_cast<long>(n) - 1) break;
            if (lo < 1) continue;
            long peak = lo;
            for (long i = lo; i <= hi; ++i)
                if (polarity * s[static_cast<size_t>(i)] > polarity * s[static_cast<size_t>(peak)]) peak = i;
            if (peak <= lo || peak >= hi) continue;  // extremum on the window edge: not a clean graduation
            const double a = polarity * s[static_cast<size_t>(peak - 1)];
            const double b = polarity * s[static_cast<size_t>(peak)];
            const double c = polarity * s[static_cast<size_t>(peak + 1)];
            const double d = a - 2 * b + c;
            const double off = d < 0 ? std::clamp(0.5 * (a - c) / d, -0.5, 0.5) : 0.0;
            idx.push_back(m);
            pos.push_back(peak + off);
        }
        const size_t k = idx.size();
        if (k < kMinGraduations) continue;
        double mi = 0, mp = 0;
        for (size_t i = 0; i < k; ++i) {
            mi += idx[i];
            mp += pos[i];
        }
        mi /= k;
        mp /= k;
        double sii = 0, sip = 0;
        for (size_t i = 0; i < k; ++i) {
            sii += (idx[i] - mi) * (idx[i] - mi);
            sip += (idx[i] - mi) * (pos[i] - mp);
        }
        if (sii <= 0) continue;
        const double slope = sip / sii;
        double sse = 0;
        for (size_t i = 0; i < k; ++i) {
            const double e = pos[i] - (mp + slope * (idx[i] - mi));
            sse += e * e;
        }
        Regression r;
        r.period = slope;
        r.count = static_cast<uint32_t>(k);
        r.residual_rms = std::sqrt(sse / k);
        // Standard error of the slope, with a floor from the sub-sample quantisation of each position.
        const double resid_var = std::max(sse / (k - 2), 1.0 / 12.0 / 16.0);
        r.period_u = std::sqrt(resid_var / sii);
        r.ok = r.residual_rms <= kMaxResidualFraction * period && std::fabs(slope - period) < 0.25 * period;
        if (r.ok && (!best.ok || r.residual_rms < best.residual_rms)) best = r;
    }
    return best;
}

bool valid_out(const void *p, uint32_t size, uint32_t abi, size_t need) {
    return p && size >= need && abi == MA_ABI_VERSION;
}

}  // namespace

extern "C" ma_status ma_calibrate_scale_gray8(ma_context *ctx, const ma_frame_v1 *frame,
                                              const ma_scale_request_v1 *request,
                                              ma_scale_calibration_v1 *out) {
    if (!out || !valid_out(out, out->struct_size, out->abi_version, sizeof(ma_scale_calibration_v1)))
        return MA_INVALID_ARGUMENT;
    ma_scale_calibration_v1 result{};
    result.struct_size = out->struct_size;
    result.abi_version = out->abi_version;
    *out = result;
    if (!ctx || !request || !valid_out(request, request->struct_size, request->abi_version, sizeof(*request)))
        return MA_INVALID_ARGUMENT;
    if (microastra::cancelled(ctx)) return MA_CANCELLED;
    const ma_status fs = ma_validate_frame(frame);
    if (fs != MA_OK) return fs;
    if (static_cast<uint64_t>(frame->width) * frame->height > MA_MEASURE_MAX_PIXELS) return MA_UNSUPPORTED;
    const double dx = request->x1 - request->x0, dy = request->y1 - request->y0;
    const double length = std::hypot(dx, dy);
    if (!std::isfinite(length) || !(request->pitch_um > 0) || !std::isfinite(request->pitch_um) ||
        !(request->pitch_u_um >= 0) || !std::isfinite(request->pitch_u_um) || request->band_half_width > 16)
        return MA_INVALID_ARGUMENT;
    for (double v : {request->x0, request->x1})
        if (!(v >= 0 && v <= frame->width - 1)) return MA_INVALID_ARGUMENT;
    for (double v : {request->y0, request->y1})
        if (!(v >= 0 && v <= frame->height - 1)) return MA_INVALID_ARGUMENT;
    if (length < MA_SCALE_MIN_SEGMENT_PX || length > MA_SCALE_MAX_SEGMENT_PX) return MA_INVALID_ARGUMENT;

    const double cx = (request->x0 + request->x1) / 2, cy = (request->y0 + request->y1) / 2;
    const double theta0 = std::atan2(dy, dx);
    const uint32_t n = static_cast<uint32_t>(std::floor(length)) + 1;

    // The graduation spacing is shortest when sampled perpendicular to the graduations, so search a
    // small range of angles around the drawn segment and keep the minimum period (refined by a
    // parabola through the neighbouring angles). This corrects a segment drawn slightly askew.
    double periods[2 * kAngleSteps + 1];
    int best = -1;
    for (int a = -kAngleSteps; a <= kAngleSteps; ++a) {
        if (microastra::cancelled(ctx)) return MA_CANCELLED;
        const Period p = autocorrelation_period(
            profile(frame, cx, cy, theta0 + a * kPi / 180, n, request->band_half_width));
        periods[a + kAngleSteps] = p.ok ? p.lag : 0;
        if (p.ok && (best < 0 || p.lag < periods[best])) best = a + kAngleSteps;
    }
    if (best < 0) return MA_AMBIGUOUS;
    double angle = best - kAngleSteps;
    if (best > 0 && best < 2 * kAngleSteps && periods[best - 1] > 0 && periods[best + 1] > 0) {
        const double a = periods[best - 1], b = periods[best], c = periods[best + 1];
        const double d = a - 2 * b + c;
        if (d > 0) angle += std::clamp(0.5 * (a - c) / d, -0.5, 0.5);
    }
    const double theta = theta0 + angle * kPi / 180;
    const auto refined = profile(frame, cx, cy, theta, n, request->band_half_width);
    const Period rough = autocorrelation_period(refined);
    if (!rough.ok) return MA_AMBIGUOUS;
    const Regression reg = regress_graduations(refined, rough.lag);
    result.correlation = rough.correlation;
    result.angle_correction_deg = angle;
    result.graduations = reg.count;
    result.residual_rms_px = reg.residual_rms;
    if (!reg.ok || !(reg.period >= MA_SCALE_MIN_PERIOD_PX)) {
        *out = result;
        return MA_AMBIGUOUS;
    }
    result.period_px = reg.period;
    result.period_u_px = reg.period_u;
    result.um_per_px = request->pitch_um / reg.period;
    // u(s)^2 = (u_pitch / p)^2 + (pitch * u_p / p^2)^2 (first-order propagation, standard uncertainty).
    const double a = request->pitch_u_um / reg.period;
    const double b = request->pitch_um * reg.period_u / (reg.period * reg.period);
    result.um_per_px_u = std::sqrt(a * a + b * b);
    *out = result;
    return MA_OK;
}

extern "C" ma_status ma_measure_length(const ma_scale_calibration_v1 *calibration, double x0, double y0,
                                       double x1, double y1, double point_u_px, ma_length_v1 *out) {
    if (!out || !valid_out(out, out->struct_size, out->abi_version, sizeof(ma_length_v1)))
        return MA_INVALID_ARGUMENT;
    ma_length_v1 result{};
    result.struct_size = out->struct_size;
    result.abi_version = out->abi_version;
    *out = result;
    if (!calibration ||
        !valid_out(calibration, calibration->struct_size, calibration->abi_version, sizeof(*calibration)))
        return MA_INVALID_ARGUMENT;
    if (!(calibration->um_per_px > 0) || !std::isfinite(calibration->um_per_px) ||
        !(calibration->um_per_px_u >= 0) || !std::isfinite(calibration->um_per_px_u))
        return MA_INVALID_ARGUMENT;
    for (double v : {x0, y0, x1, y1, point_u_px})
        if (!std::isfinite(v)) return MA_INVALID_ARGUMENT;
    if (point_u_px < 0) return MA_INVALID_ARGUMENT;
    const double d = std::hypot(x1 - x0, y1 - y0);
    // Each endpoint has independent isotropic placement uncertainty u_p; along the line this gives
    // u_d = sqrt(2) * u_p. Combined with the scale: u_L^2 = (d * u_s)^2 + (s * u_d)^2.
    const double ud = std::sqrt(2.0) * point_u_px;
    result.length_px = d;
    result.length_um = d * calibration->um_per_px;
    result.length_u_um = std::hypot(d * calibration->um_per_px_u, calibration->um_per_px * ud);
    *out = result;
    return MA_OK;
}

extern "C" ma_status ma_scale_bar(double um_per_px, uint32_t image_width_px, double target_fraction,
                                  ma_scale_bar_v1 *out) {
    if (!out || !valid_out(out, out->struct_size, out->abi_version, sizeof(ma_scale_bar_v1)))
        return MA_INVALID_ARGUMENT;
    ma_scale_bar_v1 result{};
    result.struct_size = out->struct_size;
    result.abi_version = out->abi_version;
    *out = result;
    if (!(um_per_px > 0) || !std::isfinite(um_per_px) || image_width_px < 16 || !(target_fraction >= 0.05) ||
        !(target_fraction <= 0.5))
        return MA_INVALID_ARGUMENT;
    // Largest 1, 2 or 5 x 10^k micrometres that does not exceed the target fraction of the width.
    const double target_um = target_fraction * image_width_px * um_per_px;
    const double decade = std::pow(10.0, std::floor(std::log10(target_um)));
    double chosen = decade;
    for (double m : {1.0, 2.0, 5.0, 10.0})
        if (m * decade <= target_um * (1 + 1e-12)) chosen = m * decade;
    result.length_um = chosen;
    result.length_px = chosen / um_per_px;
    *out = result;
    return MA_OK;
}
