// B26 lucky imaging of a bright target: rank frames by sharpness, keep the sharpest share, align them by
// translation to the sharpest frame and average them. Synthetic-tested (core/tests/lucky_test.cpp,
// validation/b26). No de-rotation, sub-pixel alignment or deconvolution; engineering output, not a
// measurement.
#include "engine_internal.h"
#include "microastra.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <limits>
#include <new>
#include <vector>

namespace {

constexpr uint32_t kFactor = 4;        // coarse reduction
constexpr int32_t kCoarseRadius = 12;  // reduced pixels: 48 input pixels
constexpr int32_t kFineRadius = 3;     // input pixels around the coarse shift
constexpr double kAmbiguity = 1e-5;    // normalised MSE gap between the best two candidates
constexpr double kPi = 3.14159265358979323846;
static_assert(kCoarseRadius * static_cast<int32_t>(kFactor) + kFineRadius <=
                  static_cast<int32_t>(MA_LUCKY_MARGIN),
              "search must stay inside the margin");

uint8_t at(const ma_frame_v1 *f, uint32_t x, uint32_t y) {
    return f->data[static_cast<size_t>(y) * f->row_stride_bytes + x];
}

// Mean squared 4-neighbour Laplacian of the 2x2-binned frame (bin = mean of 4), over squared mean brightness.
double sharpness(const ma_frame_v1 *f) {
    const uint32_t bw = f->width / 2, bh = f->height / 2;
    std::vector<double> b(static_cast<size_t>(bw) * bh);
    double total = 0;
    for (uint32_t y = 0; y < bh; ++y) {
        for (uint32_t x = 0; x < bw; ++x) {
            const double v = (at(f, 2 * x, 2 * y) + at(f, 2 * x + 1, 2 * y) + at(f, 2 * x, 2 * y + 1) +
                              at(f, 2 * x + 1, 2 * y + 1)) /
                             4.0;
            b[static_cast<size_t>(y) * bw + x] = v;
            total += v;
        }
    }
    const double mean = total / (static_cast<double>(bw) * bh);
    double energy = 0;
    for (uint32_t y = 1; y + 1 < bh; ++y) {
        for (uint32_t x = 1; x + 1 < bw; ++x) {
            const size_t i = static_cast<size_t>(y) * bw + x;
            const double lap = b[i - 1] + b[i + 1] + b[i - bw] + b[i + bw] - 4 * b[i];
            energy += lap * lap;
        }
    }
    energy /= static_cast<double>(bw - 2) * (bh - 2);
    return energy / std::max(1.0, mean * mean);
}

// Immerkaer fast noise estimate over the region [x0, x0+w) x [y0, y0+h) of a packed or strided image.
double noise(const uint8_t *data, size_t stride, uint32_t x0, uint32_t y0, uint32_t w, uint32_t h) {
    double sum = 0;
    for (uint32_t y = y0 + 1; y + 1 < y0 + h; ++y) {
        const uint8_t *a = data + static_cast<size_t>(y - 1) * stride;
        const uint8_t *m = data + static_cast<size_t>(y) * stride;
        const uint8_t *c = data + static_cast<size_t>(y + 1) * stride;
        for (uint32_t x = x0 + 1; x + 1 < x0 + w; ++x) {
            const int v = a[x - 1] - 2 * a[x] + a[x + 1] - 2 * m[x - 1] + 4 * m[x] - 2 * m[x + 1] + c[x - 1] -
                          2 * c[x] + c[x + 1];
            sum += std::abs(v);
        }
    }
    return std::sqrt(kPi / 2) * sum / (6.0 * (w - 2) * (h - 2));
}

void reduce(const ma_frame_v1 *f, std::vector<uint32_t> &out, uint32_t &sw, uint32_t &sh) {
    sw = f->width / kFactor;
    sh = f->height / kFactor;
    out.assign(static_cast<size_t>(sw) * sh, 0);
    for (uint32_t y = 0; y < sh; ++y) {
        for (uint32_t x = 0; x < sw; ++x) {
            uint32_t s = 0;
            for (uint32_t j = 0; j < kFactor; ++j)
                for (uint32_t i = 0; i < kFactor; ++i)
                    s += at(f, x * kFactor + i, y * kFactor + j);
            out[static_cast<size_t>(y) * sw + x] = (s + kFactor * kFactor / 2) / (kFactor * kFactor);
        }
    }
}

struct Best {
    uint64_t sse = std::numeric_limits<uint64_t>::max(), second = std::numeric_limits<uint64_t>::max();
    int32_t dx = 0, dy = 0;
    void offer(uint64_t sse_, int32_t dx_, int32_t dy_) {
        if (sse_ < sse || (sse_ == sse && (dx_ < dx || (dx_ == dx && dy_ < dy)))) {
            second = sse;
            sse = sse_;
            dx = dx_;
            dy = dy_;
        } else if (sse_ < second) {
            second = sse_;
        }
    }
    bool ambiguous(uint64_t support) const {
        return (static_cast<double>(second) - static_cast<double>(sse)) / static_cast<double>(support) <=
               kAmbiguity;
    }
};

// Reduced frames compared over the fixed interior [r, size-r) so every candidate has the same support.
ma_status coarse(ma_context *ctx, const std::vector<uint32_t> &ref, const std::vector<uint32_t> &mov,
                 uint32_t sw, uint32_t sh, Best &best, uint64_t &support) {
    const int32_t r = kCoarseRadius;
    support = static_cast<uint64_t>(sw - 2 * r) * (sh - 2 * r);
    for (int32_t dy = -r; dy <= r; ++dy) {
        if (microastra::cancelled(ctx)) return MA_CANCELLED;
        for (int32_t dx = -r; dx <= r; ++dx) {
            uint64_t sse = 0;
            for (uint32_t y = r; y < sh - r; ++y) {
                const uint32_t *a = ref.data() + static_cast<size_t>(y) * sw;
                const uint32_t *b = mov.data() + static_cast<size_t>(static_cast<int32_t>(y) + dy) * sw + dx;
                for (uint32_t x = r; x < sw - r; ++x) {
                    const int64_t d = static_cast<int64_t>(a[x]) - b[x];
                    sse += static_cast<uint64_t>(d * d);
                }
            }
            best.offer(sse, dx, dy);
        }
    }
    return MA_OK;
}

// Full-resolution search of +/-kFineRadius around (cx, cy) over the output region.
ma_status fine(ma_context *ctx, const ma_frame_v1 *ref, const ma_frame_v1 *mov, int32_t cx, int32_t cy,
               uint32_t w, uint32_t h, Best &best, uint64_t &support) {
    const uint32_t m = MA_LUCKY_MARGIN;
    support = static_cast<uint64_t>(w) * h;
    for (int32_t dy = cy - kFineRadius; dy <= cy + kFineRadius; ++dy) {
        if (microastra::cancelled(ctx)) return MA_CANCELLED;
        for (int32_t dx = cx - kFineRadius; dx <= cx + kFineRadius; ++dx) {
            uint64_t sse = 0;
            for (uint32_t y = m; y < m + h; ++y) {
                const uint8_t *a = ref->data + static_cast<size_t>(y) * ref->row_stride_bytes;
                const uint8_t *b =
                    mov->data + static_cast<size_t>(static_cast<int32_t>(y) + dy) * mov->row_stride_bytes;
                for (uint32_t x = m; x < m + w; ++x) {
                    const int32_t d = static_cast<int32_t>(a[x]) - b[static_cast<int32_t>(x) + dx];
                    sse += static_cast<uint64_t>(d * d);
                }
            }
            best.offer(sse, dx, dy);
        }
    }
    return MA_OK;
}

}  // namespace

extern "C" ma_status ma_lucky_stack_gray8(ma_context *ctx, const ma_frame_v1 *const *frames, uint32_t count,
                                          uint32_t keep_percent, uint8_t *out_pixels, size_t out_capacity,
                                          ma_lucky_v1 *info) {
    if (!info || info->struct_size < sizeof(ma_lucky_v1) || info->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    ma_lucky_v1 empty{};
    empty.struct_size = info->struct_size;
    empty.abi_version = info->abi_version;
    *info = empty;
    if (!ctx || !frames || !out_pixels || count < 2 || count > MA_LUCKY_MAX_FRAMES ||
        keep_percent < MA_LUCKY_MIN_KEEP_PERCENT || keep_percent > 100)
        return MA_INVALID_ARGUMENT;
    if (microastra::cancelled(ctx)) return MA_CANCELLED;
    for (uint32_t i = 0; i < count; ++i) {
        if (!frames[i]) return MA_INVALID_ARGUMENT;
        const ma_status s = ma_validate_frame(frames[i]);
        if (s != MA_OK) return s;
    }
    const ma_frame_v1 *first = frames[0];
    if (first->width < MA_LUCKY_MIN_SIZE || first->height < MA_LUCKY_MIN_SIZE) return MA_INVALID_ARGUMENT;
    if (static_cast<uint64_t>(first->width) * first->height > MA_REFERENCE_MAX_PIXELS) return MA_UNSUPPORTED;
    for (uint32_t i = 1; i < count; ++i) {
        const ma_frame_v1 *f = frames[i];
        if (f->width != first->width || f->height != first->height || f->colour_space != first->colour_space)
            return MA_INVALID_ARGUMENT;
    }
    const uint32_t w = first->width - 2 * MA_LUCKY_MARGIN, h = first->height - 2 * MA_LUCKY_MARGIN;
    const size_t needed = static_cast<size_t>(w) * h;
    if (out_capacity < needed) return MA_BUFFER_TOO_SMALL;
    for (uint32_t i = 0; i < count; ++i) {
        const uint8_t *d = frames[i]->data;
        const uint8_t *e = d + frames[i]->buffer_size_bytes;
        if (out_pixels < e && d < out_pixels + needed) return MA_INVALID_ARGUMENT;
    }

    ma_lucky_v1 result = empty;
    result.frame_count = count;
    try {
        std::array<uint32_t, MA_LUCKY_MAX_FRAMES> order{};
        for (uint32_t i = 0; i < count; ++i) {
            if (microastra::cancelled(ctx)) return MA_CANCELLED;
            result.sharpness[i] = sharpness(frames[i]);
            order[i] = i;
        }
        std::stable_sort(order.begin(), order.begin() + count,
                         [&](uint32_t a, uint32_t b) { return result.sharpness[a] > result.sharpness[b]; });
        const uint32_t keep = std::max(2u, (count * keep_percent + 99) / 100);
        for (uint32_t k = 0; k < keep; ++k)
            result.selected_mask |= 1u << order[k];
        const uint32_t ref_index = order[0];
        result.reference_frame = ref_index;
        if (!(result.sharpness[ref_index] > 0)) {
            *info = result;
            return MA_AMBIGUOUS;
        }
        const ma_frame_v1 *ref = frames[ref_index];
        result.stacked_mask = 1u << ref_index;
        std::vector<uint32_t> small_ref, small_mov;
        uint32_t sw = 0, sh = 0;
        reduce(ref, small_ref, sw, sh);
        for (uint32_t k = 1; k < keep; ++k) {
            const uint32_t i = order[k];
            if (!(result.sharpness[i] > 0)) continue;  // a featureless frame cannot be aligned
            reduce(frames[i], small_mov, sw, sh);
            Best c;
            uint64_t support = 0;
            ma_status s = coarse(ctx, small_ref, small_mov, sw, sh, c, support);
            if (s != MA_OK) return s;
            // Ambiguous, or best at the edge of the window (the true shift may lie beyond it): left out.
            if (c.ambiguous(support) || std::abs(c.dx) == kCoarseRadius || std::abs(c.dy) == kCoarseRadius)
                continue;
            Best f;
            s = fine(ctx, ref, frames[i], c.dx * static_cast<int32_t>(kFactor),
                     c.dy * static_cast<int32_t>(kFactor), w, h, f, support);
            if (s != MA_OK) return s;
            if (f.ambiguous(support)) continue;
            result.dx[i] = f.dx;
            result.dy[i] = f.dy;
            result.stacked_mask |= 1u << i;
        }
        uint32_t n = 0;
        for (uint32_t i = 0; i < count; ++i)
            n += (result.stacked_mask >> i) & 1u;
        if (n < 2) {
            *info = result;
            return MA_AMBIGUOUS;
        }
        std::vector<uint32_t> sum(needed, 0);
        for (uint32_t i = 0; i < count; ++i) {
            if (!(result.stacked_mask & (1u << i))) continue;
            if (microastra::cancelled(ctx)) return MA_CANCELLED;
            const ma_frame_v1 *f = frames[i];
            for (uint32_t y = 0; y < h; ++y) {
                const uint8_t *row =
                    f->data + static_cast<size_t>(static_cast<int32_t>(y + MA_LUCKY_MARGIN) + result.dy[i]) *
                                  f->row_stride_bytes;
                const int32_t xs = static_cast<int32_t>(MA_LUCKY_MARGIN) + result.dx[i];
                uint32_t *dst = sum.data() + static_cast<size_t>(y) * w;
                for (uint32_t x = 0; x < w; ++x)
                    dst[x] += row[static_cast<int32_t>(x) + xs];
            }
        }
        for (size_t p = 0; p < needed; ++p)
            out_pixels[p] = static_cast<uint8_t>((sum[p] + n / 2) / n);
        result.width = w;
        result.height = h;
        result.reference_noise =
            noise(ref->data, ref->row_stride_bytes, MA_LUCKY_MARGIN, MA_LUCKY_MARGIN, w, h);
        result.stack_noise = noise(out_pixels, w, 0, 0, w, h);
    } catch (const std::bad_alloc &) {
        return MA_OUT_OF_MEMORY;
    }
    *info = result;
    return MA_OK;
}
