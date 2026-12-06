// B23 star detection, rigid star alignment and mean stacking of GRAY8 frames, plus the angular
// separation of two image points from pinhole intrinsics. Synthetic-tested (core/tests/star_stack_test.cpp,
// validation/b23). No optical, astrometric or limiting-magnitude claim.
#include "engine_internal.h"
#include "microastra.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <new>
#include <vector>

namespace {

constexpr uint32_t kBackground = 16;  // background box half-size
constexpr int kWindow = 3;            // centroid window half-size (7x7)
constexpr int kPeak = 2;              // local-maximum neighbourhood half-size (5x5)
constexpr double kSigmas = 5.0;
constexpr double kMinThreshold = 8.0;
constexpr uint32_t kMatchStars = 20;     // brightest stars used for matching
constexpr double kMinPairDistance = 16;  // px; shorter pairs constrain rotation poorly
constexpr double kPairTolerance = 2.0;   // px; pair-length agreement
constexpr double kInlierRadius = 2.0;    // px
constexpr double kPi = 3.14159265358979323846;

struct Star {
    double x, y, flux, peak, fwhm;
};

uint8_t at(const ma_frame_v1 *f, uint32_t x, uint32_t y) {
    return f->data[static_cast<size_t>(y) * f->row_stride_bytes + x];
}

// Local background (box mean) and robust noise (1.4826 x median absolute deviation of pixel - background).
void background(const ma_frame_v1 *f, std::vector<double> &bg, double &noise) {
    const uint32_t w = f->width, h = f->height;
    std::vector<uint64_t> integral(static_cast<size_t>(w + 1) * (h + 1), 0);
    for (uint32_t y = 0; y < h; ++y) {
        uint64_t row = 0;
        for (uint32_t x = 0; x < w; ++x) {
            row += at(f, x, y);
            integral[static_cast<size_t>(y + 1) * (w + 1) + x + 1] =
                integral[static_cast<size_t>(y) * (w + 1) + x + 1] + row;
        }
    }
    bg.assign(static_cast<size_t>(w) * h, 0);
    std::vector<uint32_t> hist(512, 0);
    for (uint32_t y = 0; y < h; ++y) {
        const uint32_t y0 = y >= kBackground ? y - kBackground : 0, y1 = std::min(h, y + kBackground + 1);
        for (uint32_t x = 0; x < w; ++x) {
            const uint32_t x0 = x >= kBackground ? x - kBackground : 0, x1 = std::min(w, x + kBackground + 1);
            const auto I = [&](uint32_t yy, uint32_t xx) {
                return integral[static_cast<size_t>(yy) * (w + 1) + xx];
            };
            const double area = static_cast<double>(y1 - y0) * (x1 - x0);
            const double mean = static_cast<double>(I(y1, x1) - I(y0, x1) - I(y1, x0) + I(y0, x0)) / area;
            bg[static_cast<size_t>(y) * w + x] = mean;
            const int d = static_cast<int>(std::lround(std::fabs(at(f, x, y) - mean)));
            ++hist[static_cast<size_t>(std::min(d, 511))];
        }
    }
    const uint64_t half = (static_cast<uint64_t>(w) * h + 1) / 2;
    uint64_t seen = 0;
    int mad = 0;
    for (; mad < 511; ++mad) {
        seen += hist[static_cast<size_t>(mad)];
        if (seen >= half) break;
    }
    noise = 1.4826 * mad;
}

void detect(const ma_frame_v1 *f, std::vector<Star> &stars, double &noise, double &threshold) {
    const uint32_t w = f->width, h = f->height;
    std::vector<double> bg;
    background(f, bg, noise);
    threshold = std::max(kSigmas * noise, kMinThreshold);
    stars.clear();
    const int border = kWindow + 1;
    for (int y = border; y < static_cast<int>(h) - border; ++y) {
        for (int x = border; x < static_cast<int>(w) - border; ++x) {
            const double v = at(f, x, y) - bg[static_cast<size_t>(y) * w + x];
            if (v < threshold) continue;
            // Strict local maximum; ties broken by scan order so a flat-topped star counts once.
            bool peak = true;
            for (int j = -kPeak; j <= kPeak && peak; ++j) {
                for (int i = -kPeak; i <= kPeak; ++i) {
                    if (!i && !j) continue;
                    const int n = at(f, x + i, y + j), c = at(f, x, y);
                    if (n > c || (n == c && (j < 0 || (j == 0 && i < 0)))) {
                        peak = false;
                        break;
                    }
                }
            }
            if (!peak) continue;
            double sw = 0, sx = 0, sy = 0, sxx = 0, syy = 0, top = 0;
            for (int j = -kWindow; j <= kWindow; ++j) {
                for (int i = -kWindow; i <= kWindow; ++i) {
                    const double s = at(f, x + i, y + j) - bg[static_cast<size_t>(y + j) * w + x + i];
                    if (s <= 0) continue;
                    sw += s;
                    sx += s * i;
                    sy += s * j;
                    sxx += s * i * i;
                    syy += s * j * j;
                    top = std::max(top, s);
                }
            }
            if (sw <= 0) continue;
            const double mx = sx / sw, my = sy / sw;
            const double var = std::max(0.0, (sxx / sw - mx * mx + syy / sw - my * my) / 2);
            stars.push_back({x + mx, y + my, sw, top, 2.354820045 * std::sqrt(var)});
        }
    }
    std::stable_sort(stars.begin(), stars.end(),
                     [](const Star &a, const Star &b) { return a.flux > b.flux; });
}

struct Rigid {
    double c = 1, s = 0, tx = 0, ty = 0;  // p_ref = R p + t
    void apply(double x, double y, double &ox, double &oy) const {
        ox = c * x - s * y + tx;
        oy = s * x + c * y + ty;
    }
};

// Pairs (frame star, reference star) whose transformed distance is within the inlier radius.
uint32_t inliers(const Rigid &T, const std::vector<Star> &b, const std::vector<Star> &a, uint32_t nb,
                 uint32_t na, std::vector<std::pair<uint32_t, uint32_t>> *pairs, double *ss) {
    uint32_t n = 0;
    double sum = 0;
    if (pairs) pairs->clear();
    for (uint32_t k = 0; k < nb; ++k) {
        double x, y;
        T.apply(b[k].x, b[k].y, x, y);
        double best = kInlierRadius * kInlierRadius;
        int32_t hit = -1;
        for (uint32_t i = 0; i < na; ++i) {
            const double dx = a[i].x - x, dy = a[i].y - y, d = dx * dx + dy * dy;
            if (d <= best) {
                best = d;
                hit = static_cast<int32_t>(i);
            }
        }
        if (hit >= 0) {
            ++n;
            sum += best;
            if (pairs) pairs->push_back({k, static_cast<uint32_t>(hit)});
        }
    }
    if (ss) *ss = sum;
    return n;
}

// Least-squares rotation + translation mapping frame points onto reference points.
Rigid fit(const std::vector<Star> &b, const std::vector<Star> &a,
          const std::vector<std::pair<uint32_t, uint32_t>> &pairs) {
    double bx = 0, by = 0, ax = 0, ay = 0;
    for (auto [k, i] : pairs) {
        bx += b[k].x;
        by += b[k].y;
        ax += a[i].x;
        ay += a[i].y;
    }
    const double n = static_cast<double>(pairs.size());
    bx /= n;
    by /= n;
    ax /= n;
    ay /= n;
    double sc = 0, ss = 0;
    for (auto [k, i] : pairs) {
        const double px = b[k].x - bx, py = b[k].y - by, qx = a[i].x - ax, qy = a[i].y - ay;
        sc += px * qx + py * qy;
        ss += px * qy - py * qx;
    }
    const double r = std::hypot(sc, ss);
    Rigid T;
    if (r > 0) {
        T.c = sc / r;
        T.s = ss / r;
    }
    T.tx = ax - (T.c * bx - T.s * by);
    T.ty = ay - (T.s * bx + T.c * by);
    return T;
}

// Rigid transform frame -> reference, or false when fewer than MA_STAR_MIN_MATCHES stars match or a clearly
// different transform matches as many stars (ambiguous, e.g. a regular pattern).
bool match(const std::vector<Star> &b, const std::vector<Star> &a, Rigid &out, uint32_t &matched,
           double &rms) {
    const uint32_t na = std::min<uint32_t>(kMatchStars, static_cast<uint32_t>(a.size()));
    const uint32_t nb = std::min<uint32_t>(kMatchStars, static_cast<uint32_t>(b.size()));
    matched = 0;
    rms = 0;
    if (na < MA_STAR_MIN_MATCHES || nb < MA_STAR_MIN_MATCHES) return false;
    uint32_t best_n = 0, second_n = 0;
    double best_ss = 0;
    Rigid best, second;
    for (uint32_t i = 0; i < na; ++i) {
        for (uint32_t j = i + 1; j < na; ++j) {
            const double dax = a[j].x - a[i].x, day = a[j].y - a[i].y, da = std::hypot(dax, day);
            if (da < kMinPairDistance) continue;
            for (uint32_t k = 0; k < nb; ++k) {
                for (uint32_t l = 0; l < nb; ++l) {
                    if (k == l) continue;
                    const double dbx = b[l].x - b[k].x, dby = b[l].y - b[k].y;
                    if (std::fabs(std::hypot(dbx, dby) - da) > kPairTolerance) continue;
                    const double theta = std::atan2(day, dax) - std::atan2(dby, dbx);
                    Rigid T;
                    T.c = std::cos(theta);
                    T.s = std::sin(theta);
                    T.tx = a[i].x - (T.c * b[k].x - T.s * b[k].y);
                    T.ty = a[i].y - (T.s * b[k].x + T.c * b[k].y);
                    double ss = 0;
                    const uint32_t n = inliers(T, b, a, nb, na, nullptr, &ss);
                    const auto differs = [&](const Rigid &U) {
                        double x0, y0, x1, y1;
                        // Compare where the two transforms send the frame centre of mass of the matched
                        // stars.
                        T.apply(b[k].x, b[k].y, x0, y0);
                        U.apply(b[k].x, b[k].y, x1, y1);
                        double x2, y2, x3, y3;
                        T.apply(b[l].x, b[l].y, x2, y2);
                        U.apply(b[l].x, b[l].y, x3, y3);
                        return std::hypot(x0 - x1, y0 - y1) > 3 * kInlierRadius ||
                               std::hypot(x2 - x3, y2 - y3) > 3 * kInlierRadius;
                    };
                    if (n > best_n || (n == best_n && ss < best_ss)) {
                        if (best_n > 0 && differs(best)) {
                            second_n = std::max(second_n, best_n);
                            second = best;
                        }
                        best_n = n;
                        best_ss = ss;
                        best = T;
                    } else if (n > second_n && differs(best)) {
                        second_n = n;
                        second = T;
                    }
                }
            }
        }
    }
    if (best_n < MA_STAR_MIN_MATCHES || second_n >= best_n) return false;
    std::vector<std::pair<uint32_t, uint32_t>> pairs;
    Rigid T = best;
    for (int iter = 0; iter < 3; ++iter) {
        inliers(T, b, a, nb, na, &pairs, nullptr);
        if (pairs.size() < MA_STAR_MIN_MATCHES) return false;
        T = fit(b, a, pairs);
    }
    double ss = 0;
    matched = inliers(T, b, a, nb, na, &pairs, &ss);
    if (matched < MA_STAR_MIN_MATCHES) return false;
    rms = std::sqrt(ss / matched);
    out = T;
    return true;
}

double bilinear(const ma_frame_v1 *f, double x, double y) {
    const int x0 = static_cast<int>(std::floor(x)), y0 = static_cast<int>(std::floor(y));
    const double fx = x - x0, fy = y - y0;
    const int x1 = std::min(x0 + 1, static_cast<int>(f->width) - 1),
              y1 = std::min(y0 + 1, static_cast<int>(f->height) - 1);
    const double top = at(f, x0, y0) * (1 - fx) + at(f, x1, y0) * fx;
    const double bottom = at(f, x0, y1) * (1 - fx) + at(f, x1, y1) * fx;
    return top * (1 - fy) + bottom * fy;
}

bool overlaps(const void *a, size_t na, const void *b, size_t nb) {
    const auto x = reinterpret_cast<uintptr_t>(a), y = reinterpret_cast<uintptr_t>(b);
    return x < y + nb && y < x + na;
}

}  // namespace

extern "C" ma_status ma_detect_stars_gray8(ma_context *ctx, const ma_frame_v1 *frame, ma_star_v1 *out_stars,
                                           uint32_t capacity, ma_star_list_v1 *info) {
    if (!info || info->struct_size < sizeof(ma_star_list_v1) || info->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    ma_star_list_v1 result{};
    result.struct_size = info->struct_size;
    result.abi_version = info->abi_version;
    *info = result;
    if (!ctx || (capacity && !out_stars)) return MA_INVALID_ARGUMENT;
    if (microastra::cancelled(ctx)) return MA_CANCELLED;
    const ma_status fs = ma_validate_frame(frame);
    if (fs != MA_OK) return fs;
    if (frame->width < MA_STAR_MIN_SIZE || frame->height < MA_STAR_MIN_SIZE) return MA_INVALID_ARGUMENT;
    if (static_cast<uint64_t>(frame->width) * frame->height > MA_MEASURE_MAX_PIXELS) return MA_UNSUPPORTED;
    try {
        std::vector<Star> stars;
        detect(frame, stars, result.noise, result.threshold);
        result.stars_total = static_cast<uint32_t>(stars.size());
        result.stars_written = std::min(capacity, result.stars_total);
        for (uint32_t i = 0; i < result.stars_written; ++i)
            out_stars[i] = {stars[i].x, stars[i].y, stars[i].flux, stars[i].peak, stars[i].fwhm};
        *info = result;
        return stars.empty() ? MA_AMBIGUOUS : MA_OK;
    } catch (const std::bad_alloc &) {
        return MA_OUT_OF_MEMORY;
    }
}

extern "C" ma_status ma_star_stack_gray8(ma_context *ctx, const ma_frame_v1 *const *frames, uint32_t count,
                                         uint8_t *out_pixels, size_t out_capacity, ma_star_stack_v1 *info) {
    if (!info || info->struct_size < sizeof(ma_star_stack_v1) || info->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    ma_star_stack_v1 result{};
    result.struct_size = info->struct_size;
    result.abi_version = info->abi_version;
    *info = result;
    if (!ctx || !frames || !out_pixels || count < 2 || count > MA_STAR_MAX_FRAMES) return MA_INVALID_ARGUMENT;
    if (microastra::cancelled(ctx)) return MA_CANCELLED;
    for (uint32_t i = 0; i < count; ++i) {
        if (!frames[i]) return MA_INVALID_ARGUMENT;
        const ma_status s = ma_validate_frame(frames[i]);
        if (s != MA_OK) return s;
        if (frames[i]->width != frames[0]->width || frames[i]->height != frames[0]->height ||
            frames[i]->colour_space != frames[0]->colour_space)
            return MA_INVALID_ARGUMENT;
    }
    const uint32_t W = frames[0]->width, H = frames[0]->height;
    if (W < MA_STAR_MIN_SIZE || H < MA_STAR_MIN_SIZE) return MA_INVALID_ARGUMENT;
    if (static_cast<uint64_t>(W) * H > MA_MEASURE_MAX_PIXELS) return MA_UNSUPPORTED;
    const size_t n = static_cast<size_t>(W) * H;
    if (out_capacity < n) return MA_BUFFER_TOO_SMALL;
    for (uint32_t i = 0; i < count; ++i)
        if (overlaps(out_pixels, n, frames[i]->data, frames[i]->buffer_size_bytes))
            return MA_INVALID_ARGUMENT;

    try {
        result.frame_count = count;
        result.width = W;
        result.height = H;
        std::vector<std::vector<Star>> stars(count);
        for (uint32_t i = 0; i < count; ++i) {
            if (microastra::cancelled(ctx)) return MA_CANCELLED;
            double noise = 0, threshold = 0;
            detect(frames[i], stars[i], noise, threshold);
        }
        // Reference: of the (up to) three frames with the most stars, the one most other frames align to, so
        // a single stray frame (a different field, or a cloud) cannot become the reference.
        std::vector<uint32_t> order(count);
        for (uint32_t i = 0; i < count; ++i)
            order[i] = i;
        std::stable_sort(order.begin(), order.end(),
                         [&](uint32_t a, uint32_t b) { return stars[a].size() > stars[b].size(); });
        struct Fit {
            Rigid T;
            uint32_t matched = 0;
            double rms = 0;
            bool ok = false;
        };
        std::vector<Fit> fits;
        uint32_t ref = order[0], aligned = 0;
        for (uint32_t c = 0; c < std::min<uint32_t>(3, count); ++c) {
            const uint32_t r = order[c];
            if (stars[r].size() < MA_STAR_MIN_MATCHES) break;
            std::vector<Fit> trial(count);
            uint32_t n = 1;
            for (uint32_t i = 0; i < count; ++i) {
                if (microastra::cancelled(ctx)) return MA_CANCELLED;
                if (i == r) continue;
                trial[i].ok = match(stars[i], stars[r], trial[i].T, trial[i].matched, trial[i].rms);
                n += trial[i].ok;
            }
            if (n > aligned) {
                aligned = n;
                ref = r;
                fits = std::move(trial);
            }
            if (n == count) break;
        }
        if (fits.empty()) fits.assign(count, Fit{});
        result.reference_frame = ref;
        result.stars_reference = static_cast<uint32_t>(stars[ref].size());
        std::vector<Rigid> transform(count);
        for (uint32_t i = 0; i < count; ++i) {
            if (i == ref) {
                result.aligned_mask |= 1u << i;
                result.matched[i] = static_cast<uint32_t>(std::min<size_t>(stars[i].size(), kMatchStars));
                continue;
            }
            result.matched[i] = fits[i].matched;
            if (!fits[i].ok) continue;
            const Rigid &T = fits[i].T;
            transform[i] = T;
            result.aligned_mask |= 1u << i;
            result.angle_deg[i] = std::atan2(T.s, T.c) * 180 / kPi;
            result.dx[i] = T.tx;
            result.dy[i] = T.ty;
            result.residual_px[i] = fits[i].rms;
        }
        if (aligned < 2 || result.stars_reference < MA_STAR_MIN_MATCHES) {
            *info = result;
            return MA_AMBIGUOUS;
        }
        // Inverse transforms: frame point = R^T (p_ref - t).
        uint32_t min_coverage = count;
        for (uint32_t y = 0; y < H; ++y) {
            if (microastra::cancelled(ctx)) return MA_CANCELLED;
            for (uint32_t x = 0; x < W; ++x) {
                double sum = 0;
                uint32_t used = 0;
                for (uint32_t i = 0; i < count; ++i) {
                    if (!(result.aligned_mask & (1u << i))) continue;
                    if (i == ref) {
                        sum += at(frames[i], x, y);
                        ++used;
                        continue;
                    }
                    const Rigid &T = transform[i];
                    const double px = x - T.tx, py = y - T.ty;
                    const double fx = T.c * px + T.s * py, fy = -T.s * px + T.c * py;
                    if (fx < 0 || fy < 0 || fx > W - 1 || fy > H - 1) continue;
                    sum += bilinear(frames[i], fx, fy);
                    ++used;
                }
                min_coverage = std::min(min_coverage, used);
                out_pixels[static_cast<size_t>(y) * W + x] =
                    static_cast<uint8_t>(std::lround(std::clamp(sum / used, 0.0, 255.0)));
            }
        }
        result.min_coverage = min_coverage;
        *info = result;
        return MA_OK;
    } catch (const std::bad_alloc &) {
        return MA_OUT_OF_MEMORY;
    }
}

extern "C" ma_status ma_angular_separation(const ma_intrinsics_v1 *k, double x0, double y0, double x1,
                                           double y1, double point_u_px, ma_angle_v1 *out) {
    if (!out || out->struct_size < sizeof(ma_angle_v1) || out->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    ma_angle_v1 result{};
    result.struct_size = out->struct_size;
    result.abi_version = out->abi_version;
    *out = result;
    if (!k || k->struct_size < sizeof(ma_intrinsics_v1) || k->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    const double vals[] = {k->fx, k->fy, k->cx, k->cy, k->focal_u_rel, x0, y0, x1, y1, point_u_px};
    for (double v : vals)
        if (!std::isfinite(v)) return MA_INVALID_ARGUMENT;
    if (k->fx <= 0 || k->fy <= 0 || k->focal_u_rel < 0 || point_u_px < 0) return MA_INVALID_ARGUMENT;
    const auto angle = [&](double ax, double ay, double bx, double by, double scale) {
        const double fx = k->fx * scale, fy = k->fy * scale;
        const double ux = (ax - k->cx) / fx, uy = (ay - k->cy) / fy, vx = (bx - k->cx) / fx,
                     vy = (by - k->cy) / fy;
        // atan2(|u x v|, u . v) is accurate for small and large angles alike.
        const double cx = uy - vy, cy = vx - ux, cz = ux * vy - uy * vx;
        return std::atan2(std::sqrt(cx * cx + cy * cy + cz * cz), ux * vx + uy * vy + 1.0);
    };
    const double theta = angle(x0, y0, x1, y1, 1.0);
    const double h = 0.01, e = 1e-4;
    const double d[] = {
        (angle(x0 + h, y0, x1, y1, 1) - angle(x0 - h, y0, x1, y1, 1)) / (2 * h),
        (angle(x0, y0 + h, x1, y1, 1) - angle(x0, y0 - h, x1, y1, 1)) / (2 * h),
        (angle(x0, y0, x1 + h, y1, 1) - angle(x0, y0, x1 - h, y1, 1)) / (2 * h),
        (angle(x0, y0, x1, y1 + h, 1) - angle(x0, y0, x1, y1 - h, 1)) / (2 * h),
    };
    double var = 0;
    for (double g : d)
        var += g * g * point_u_px * point_u_px;
    const double df = (angle(x0, y0, x1, y1, 1 + e) - angle(x0, y0, x1, y1, 1 - e)) / (2 * e);
    var += df * df * k->focal_u_rel * k->focal_u_rel;
    result.angle_deg = theta * 180 / kPi;
    result.angle_u_deg = std::sqrt(var) * 180 / kPi;
    *out = result;
    return MA_OK;
}
