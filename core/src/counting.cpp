// B22 counting of resolved objects in a GRAY8 image: background flattening, Otsu threshold,
// 8-connected components, and explicit abstention when the image does not support a count.
// Synthetic-tested (core/tests/counting_test.cpp, validation/b22). Counting is of image regions;
// it is not identification and carries no biological or medical claim.
#include "engine_internal.h"
#include "microastra.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <new>
#include <vector>

namespace {

constexpr uint32_t kBackground = 32;      // background box half-size
constexpr double kMinSeparability = 0.5;  // Otsu effectiveness needed to count
constexpr double kClumpFactor = 3.0;  // area relative to the median that suggests several touching objects
constexpr double kElongation = 1.5;   // major/minor axis ratio that suggests a touching pair
constexpr double kMaxClumpFraction = 0.2;

// Flattened image: 128 + (pixel - local box mean), clamped to 0..255, so uneven illumination does
// not decide which pixels belong to objects.
void flatten(const ma_frame_v1 *f, std::vector<uint8_t> &out) {
    const uint32_t w = f->width, h = f->height;
    std::vector<uint64_t> integral(static_cast<size_t>(w + 1) * (h + 1), 0);
    for (uint32_t y = 0; y < h; ++y) {
        uint64_t row = 0;
        const uint8_t *src = f->data + static_cast<size_t>(y) * f->row_stride_bytes;
        for (uint32_t x = 0; x < w; ++x) {
            row += src[x];
            integral[static_cast<size_t>(y + 1) * (w + 1) + x + 1] =
                integral[static_cast<size_t>(y) * (w + 1) + x + 1] + row;
        }
    }
    out.assign(static_cast<size_t>(w) * h, 0);
    for (uint32_t y = 0; y < h; ++y) {
        const uint32_t y0 = y >= kBackground ? y - kBackground : 0, y1 = std::min(h, y + kBackground + 1);
        const uint8_t *src = f->data + static_cast<size_t>(y) * f->row_stride_bytes;
        for (uint32_t x = 0; x < w; ++x) {
            const uint32_t x0 = x >= kBackground ? x - kBackground : 0, x1 = std::min(w, x + kBackground + 1);
            const auto at = [&](uint32_t yy, uint32_t xx) {
                return integral[static_cast<size_t>(yy) * (w + 1) + xx];
            };
            const uint64_t sum = at(y1, x1) - at(y0, x1) - at(y1, x0) + at(y0, x0);
            const uint64_t area = static_cast<uint64_t>(y1 - y0) * (x1 - x0);
            const int64_t mean = static_cast<int64_t>((sum + area / 2) / area);
            const int64_t v = 128 + static_cast<int64_t>(src[x]) - mean;
            out[static_cast<size_t>(y) * w + x] = static_cast<uint8_t>(std::clamp<int64_t>(v, 0, 255));
        }
    }
}

// Otsu threshold t: class 0 = values <= t, class 1 = values > t. Returns separability eta.
double otsu(const std::vector<uint8_t> &img, uint32_t &threshold) {
    uint64_t hist[256] = {};
    for (uint8_t v : img)
        ++hist[v];
    const double n = static_cast<double>(img.size());
    double total_mean = 0;
    for (int i = 0; i < 256; ++i)
        total_mean += i * static_cast<double>(hist[i]);
    total_mean /= n;
    double total_var = 0;
    for (int i = 0; i < 256; ++i)
        total_var += (i - total_mean) * (i - total_mean) * static_cast<double>(hist[i]);
    total_var /= n;
    double w0 = 0, sum0 = 0, best = -1;
    threshold = 128;
    for (int t = 0; t < 255; ++t) {
        w0 += static_cast<double>(hist[t]);
        sum0 += t * static_cast<double>(hist[t]);
        if (w0 == 0 || w0 == n) continue;
        const double m0 = sum0 / w0, m1 = (total_mean * n - sum0) / (n - w0);
        const double between = (w0 / n) * (1 - w0 / n) * (m0 - m1) * (m0 - m1);
        if (between > best) {
            best = between;
            threshold = static_cast<uint32_t>(t);
        }
    }
    return total_var > 0 && best > 0 ? best / total_var : 0.0;
}

}  // namespace

extern "C" ma_status ma_count_objects_gray8(ma_context *ctx, const ma_frame_v1 *frame, uint32_t polarity,
                                            uint32_t min_area_px, ma_object_v1 *out_objects,
                                            uint32_t capacity, ma_count_v1 *info) {
    if (!info || info->struct_size < sizeof(ma_count_v1) || info->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    ma_count_v1 result{};
    result.struct_size = info->struct_size;
    result.abi_version = info->abi_version;
    *info = result;
    if (!ctx || polarity > MA_COUNT_POLARITY_BRIGHT || min_area_px < 1 || (capacity && !out_objects))
        return MA_INVALID_ARGUMENT;
    if (microastra::cancelled(ctx)) return MA_CANCELLED;
    const ma_status fs = ma_validate_frame(frame);
    if (fs != MA_OK) return fs;
    const uint32_t w = frame->width, h = frame->height;
    if (w < 16 || h < 16) return MA_INVALID_ARGUMENT;
    if (static_cast<uint64_t>(w) * h > MA_MEASURE_MAX_PIXELS) return MA_UNSUPPORTED;

    try {
        std::vector<uint8_t> flat;
        flatten(frame, flat);
        if (microastra::cancelled(ctx)) return MA_CANCELLED;
        uint32_t t = 0;
        result.separability = otsu(flat, t);
        result.threshold = t;
        // Objects are the minority class unless the caller says which polarity they have.
        uint64_t above = 0;
        for (uint8_t v : flat)
            above += v > t;
        const bool bright = polarity == MA_COUNT_POLARITY_BRIGHT ||
                            (polarity == MA_COUNT_POLARITY_AUTO && above * 2 < flat.size());
        result.polarity = bright ? MA_COUNT_POLARITY_BRIGHT : MA_COUNT_POLARITY_DARK;

        std::vector<int32_t> label(flat.size(), -1);
        std::vector<ma_object_v1> objects;
        std::vector<double> elongation;
        std::vector<uint32_t> stack;
        const auto inside = [&](size_t p) { return bright ? flat[p] > t : flat[p] <= t; };
        for (uint32_t y = 0; y < h; ++y) {
            if (microastra::cancelled(ctx)) return MA_CANCELLED;
            for (uint32_t x = 0; x < w; ++x) {
                const size_t p0 = static_cast<size_t>(y) * w + x;
                if (label[p0] >= 0 || !inside(p0)) continue;
                const auto id = static_cast<int32_t>(objects.size());
                ma_object_v1 o{0, 0, 0, 0, x, y, x, y};
                double ax = 0, ay = 0, axx = 0, ayy = 0, axy = 0;
                label[p0] = id;
                stack.assign(1, static_cast<uint32_t>(p0));
                while (!stack.empty()) {
                    const uint32_t p = stack.back();
                    stack.pop_back();
                    const uint32_t px = p % w, py = p / w;
                    ++o.area_px;
                    ax += px;
                    ay += py;
                    axx += static_cast<double>(px) * px;
                    ayy += static_cast<double>(py) * py;
                    axy += static_cast<double>(px) * py;
                    o.x0 = std::min(o.x0, px);
                    o.x1 = std::max(o.x1, px);
                    o.y0 = std::min(o.y0, py);
                    o.y1 = std::max(o.y1, py);
                    for (int dy = -1; dy <= 1; ++dy)
                        for (int dx = -1; dx <= 1; ++dx) {
                            const int nx = static_cast<int>(px) + dx, ny = static_cast<int>(py) + dy;
                            if (nx < 0 || ny < 0 || nx >= static_cast<int>(w) || ny >= static_cast<int>(h))
                                continue;
                            const size_t q = static_cast<size_t>(ny) * w + static_cast<size_t>(nx);
                            if (label[q] >= 0 || !inside(q)) continue;
                            label[q] = id;
                            stack.push_back(static_cast<uint32_t>(q));
                        }
                }
                o.cx = ax / o.area_px;
                o.cy = ay / o.area_px;
                // Axis ratio from the second central moments (eigenvalues of the covariance).
                const double cxx = axx / o.area_px - o.cx * o.cx + 1.0 / 12,
                             cyy = ayy / o.area_px - o.cy * o.cy + 1.0 / 12;
                const double cxy = axy / o.area_px - o.cx * o.cy;
                const double tr = cxx + cyy, det = cxx * cyy - cxy * cxy;
                const double disc = std::sqrt(std::max(0.0, tr * tr / 4 - det));
                const double l1 = tr / 2 + disc, l2 = std::max(1e-9, tr / 2 - disc);
                elongation.push_back(std::sqrt(l1 / l2));
                objects.push_back(o);
            }
        }
        result.objects_total = static_cast<uint32_t>(objects.size());

        // Classify: edge, unresolved, counted; then clumps relative to the counted median area.
        std::vector<uint32_t> areas;
        for (auto &o : objects) {
            if (o.x0 == 0 || o.y0 == 0 || o.x1 == w - 1 || o.y1 == h - 1) {
                o.flags = MA_OBJECT_EDGE;
                ++result.edge;
            } else if (o.area_px < min_area_px) {
                o.flags = MA_OBJECT_UNRESOLVED;
                ++result.unresolved;
            } else {
                o.flags = MA_OBJECT_COUNTED;
                areas.push_back(o.area_px);
            }
        }
        result.counted = static_cast<uint32_t>(areas.size());
        if (!areas.empty()) {
            std::sort(areas.begin(), areas.end());
            const size_t m = areas.size();
            result.median_area_px = m % 2 ? areas[m / 2] : 0.5 * (areas[m / 2 - 1] + areas[m / 2]);
        }
        result.count_low = result.counted;
        result.count_high = result.counted;
        for (size_t i = 0; i < objects.size(); ++i) {
            auto &o = objects[i];
            if (!(o.flags & MA_OBJECT_COUNTED) || result.median_area_px <= 0) continue;
            const double ratio = o.area_px / result.median_area_px;
            if (ratio > kClumpFactor || elongation[i] > kElongation) {
                o.flags |= MA_OBJECT_CLUMP;
                ++result.clumps;
                // A clump holds at least two objects and plausibly about area / median of them.
                result.count_high += std::max<uint32_t>(1, static_cast<uint32_t>(ratio + 0.5) - 1);
            }
        }
        const uint32_t n = std::min<uint32_t>(capacity, static_cast<uint32_t>(objects.size()));
        for (uint32_t i = 0; i < n; ++i)
            out_objects[i] = objects[i];
        result.objects_written = n;
    } catch (const std::bad_alloc &) {
        return MA_OUT_OF_MEMORY;
    }
    *info = result;
    if (result.separability < kMinSeparability || result.counted == 0 || result.unresolved > result.counted ||
        result.clumps > kMaxClumpFraction * result.counted)
        return MA_AMBIGUOUS;
    return MA_OK;
}
