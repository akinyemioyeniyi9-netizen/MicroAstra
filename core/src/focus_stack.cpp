// B21 focus stacking (extended depth of field) for GRAY8 frames taken at different focus
// distances. Frames are aligned by integer translation (coarse 4x reduced search, then full
// resolution) to the frame with the most overall detail, a per-pixel focus measure (windowed
// modified Laplacian) chooses the sharpest frame at each pixel, the choice is median-filtered,
// and pixels with too little detail in every frame are marked undetermined in the index map.
//
// Limits (documented, not hidden): translation only, no correction of focus breathing
// (magnification change between slices) or rotation, no sub-pixel alignment. The output only
// contains pixel values that were captured in some frame; nothing is synthesised. Synthetic-tested
// (core/tests/focus_stack_test.cpp, validation/b21); physical acceptance needs device evidence.
#include "engine_internal.h"
#include "microastra.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <new>
#include <vector>

namespace {

constexpr uint32_t kFactor = 4;             // coarse reduction
constexpr uint32_t kRadius = 4;             // search radius at each level
constexpr uint32_t kWindow = 4;             // focus measure box half-size
constexpr uint32_t kMedian = 2;             // index median filter half-size (5x5)
constexpr uint64_t kMinFocusPerPixel = 16;  // mean windowed modified Laplacian needed to decide

ma_frame_v1 view(const ma_frame_v1 *f, uint32_t x0, uint32_t y0, uint32_t w, uint32_t h) {
    ma_frame_v1 v = *f;
    v.data = f->data + static_cast<size_t>(y0) * f->row_stride_bytes + x0;
    v.width = w;
    v.height = h;
    v.buffer_size_bytes = static_cast<size_t>(h - 1) * f->row_stride_bytes + w;
    return v;
}

void reduce(const ma_frame_v1 *f, std::vector<uint8_t> &out, uint32_t &w, uint32_t &h) {
    w = f->width / kFactor;
    h = f->height / kFactor;
    out.assign(static_cast<size_t>(w) * h, 0);
    for (uint32_t y = 0; y < h; ++y)
        for (uint32_t x = 0; x < w; ++x) {
            uint32_t sum = 0;
            for (uint32_t j = 0; j < kFactor; ++j) {
                const uint8_t *row = f->data + static_cast<size_t>(y * kFactor + j) * f->row_stride_bytes;
                for (uint32_t i = 0; i < kFactor; ++i)
                    sum += row[x * kFactor + i];
            }
            out[static_cast<size_t>(y) * w + x] = static_cast<uint8_t>((sum + 8) / 16);
        }
}

// Modified Laplacian |2I - I(x-1) - I(x+1)| + |2I - I(y-1) - I(y+1)| (Nayar & Nakagawa).
void modified_laplacian(const ma_frame_v1 *f, std::vector<uint32_t> &out) {
    const uint32_t w = f->width, h = f->height;
    out.assign(static_cast<size_t>(w) * h, 0);
    for (uint32_t y = 1; y + 1 < h; ++y) {
        const uint8_t *up = f->data + static_cast<size_t>(y - 1) * f->row_stride_bytes;
        const uint8_t *row = f->data + static_cast<size_t>(y) * f->row_stride_bytes;
        const uint8_t *down = f->data + static_cast<size_t>(y + 1) * f->row_stride_bytes;
        for (uint32_t x = 1; x + 1 < w; ++x) {
            const int c = 2 * row[x];
            const int lx = c - row[x - 1] - row[x + 1];
            const int ly = c - up[x] - down[x];
            out[static_cast<size_t>(y) * w + x] =
                static_cast<uint32_t>((lx < 0 ? -lx : lx) + (ly < 0 ? -ly : ly));
        }
    }
}

// Box sum of half-size r using an integral image; edges use the clipped window.
void box_sum(const std::vector<uint32_t> &in, uint32_t w, uint32_t h, uint32_t r,
             std::vector<uint64_t> &out) {
    std::vector<uint64_t> integral(static_cast<size_t>(w + 1) * (h + 1), 0);
    for (uint32_t y = 0; y < h; ++y) {
        uint64_t row = 0;
        for (uint32_t x = 0; x < w; ++x) {
            row += in[static_cast<size_t>(y) * w + x];
            integral[static_cast<size_t>(y + 1) * (w + 1) + x + 1] =
                integral[static_cast<size_t>(y) * (w + 1) + x + 1] + row;
        }
    }
    out.assign(static_cast<size_t>(w) * h, 0);
    for (uint32_t y = 0; y < h; ++y) {
        const uint32_t y0 = y >= r ? y - r : 0, y1 = std::min(h, y + r + 1);
        for (uint32_t x = 0; x < w; ++x) {
            const uint32_t x0 = x >= r ? x - r : 0, x1 = std::min(w, x + r + 1);
            const auto at = [&](uint32_t yy, uint32_t xx) {
                return integral[static_cast<size_t>(yy) * (w + 1) + xx];
            };
            out[static_cast<size_t>(y) * w + x] = at(y1, x1) - at(y0, x1) - at(y1, x0) + at(y0, x0);
        }
    }
}

// Best integer shift on the reduced frames by exhaustive SSD over the shared interior. Unlike the
// public registration, a near-tie is not refused: at this level a half-way shift (e.g. 14 px =
// 3.5 reduced px) legitimately ties two neighbours, and the full-resolution search (+/-4 px)
// that follows resolves it. Returns false only for a flat (zero-variance) reference.
bool coarse_shift(const std::vector<uint8_t> &a, const std::vector<uint8_t> &b, uint32_t w, uint32_t h,
                  int32_t &dx, int32_t &dy) {
    const int32_t r = static_cast<int32_t>(kRadius);
    uint64_t best = UINT64_MAX;
    uint64_t worst = 0;
    for (int32_t sy = -r; sy <= r; ++sy)
        for (int32_t sx = -r; sx <= r; ++sx) {
            uint64_t sse = 0;
            for (uint32_t y = kRadius; y + kRadius < h; ++y)
                for (uint32_t x = kRadius; x + kRadius < w; ++x) {
                    const int d = static_cast<int>(a[static_cast<size_t>(y) * w + x]) -
                                  b[static_cast<size_t>(static_cast<int32_t>(y) + sy) * w +
                                    static_cast<uint32_t>(static_cast<int32_t>(x) + sx)];
                    sse += static_cast<uint64_t>(d * d);
                }
            if (sse < best) {
                best = sse;
                dx = sx;
                dy = sy;
            }
            worst = std::max(worst, sse);
        }
    return worst > best;
}

}  // namespace

extern "C" ma_status ma_focus_stack_gray8(ma_context *ctx, const ma_frame_v1 *const *frames, uint32_t count,
                                          uint8_t *out_pixels, uint8_t *out_index, size_t out_capacity,
                                          ma_focus_stack_v1 *info) {
    if (!info || info->struct_size < sizeof(ma_focus_stack_v1) || info->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    ma_focus_stack_v1 result{};
    result.struct_size = info->struct_size;
    result.abi_version = info->abi_version;
    *info = result;
    if (!ctx || !frames || !out_pixels || count < 2 || count > MA_FOCUS_MAX_FRAMES)
        return MA_INVALID_ARGUMENT;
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
    if (W < MA_FOCUS_MIN_SIZE || H < MA_FOCUS_MIN_SIZE) return MA_INVALID_ARGUMENT;
    if (static_cast<uint64_t>(W) * H > MA_MEASURE_MAX_PIXELS) return MA_UNSUPPORTED;
    const uint32_t ow = W - 2 * MA_FOCUS_BORDER, oh = H - 2 * MA_FOCUS_BORDER;
    const size_t n = static_cast<size_t>(ow) * oh;
    if (out_capacity < n) return MA_BUFFER_TOO_SMALL;
    const auto ob = reinterpret_cast<uintptr_t>(out_pixels), oe = ob + n;
    for (uint32_t i = 0; i < count; ++i) {
        const auto ib = reinterpret_cast<uintptr_t>(frames[i]->data), ie = ib + frames[i]->buffer_size_bytes;
        if (ob < ie && ib < oe) return MA_INVALID_ARGUMENT;
        if (out_index) {
            const auto xb = reinterpret_cast<uintptr_t>(out_index), xe = xb + n;
            if (xb < ie && ib < xe) return MA_INVALID_ARGUMENT;
        }
    }
    if (out_index) {
        const auto xb = reinterpret_cast<uintptr_t>(out_index), xe = xb + n;
        if (xb < oe && ob < xe) return MA_INVALID_ARGUMENT;
    }

    try {
        // Reference: the frame with the most overall detail.
        std::vector<uint32_t> lap;
        uint64_t best_energy = 0;
        for (uint32_t i = 0; i < count; ++i) {
            if (microastra::cancelled(ctx)) return MA_CANCELLED;
            modified_laplacian(frames[i], lap);
            uint64_t e = 0;
            for (uint32_t v : lap)
                e += v;
            if (i == 0 || e > best_energy) {
                best_energy = e;
                result.reference_frame = i;
            }
        }
        const ma_frame_v1 *ref = frames[result.reference_frame];

        // Alignment: coarse on 4x reduced frames (radius 4 => +/-16 px), then fine (+/-4 px).
        std::vector<uint8_t> small_ref, small_mov;
        uint32_t sw = 0, sh = 0;
        reduce(ref, small_ref, sw, sh);
        const uint32_t cw = W - 2 * MA_FOCUS_MARGIN, ch = H - 2 * MA_FOCUS_MARGIN;
        for (uint32_t i = 0; i < count; ++i) {
            if (i == result.reference_frame) continue;
            if (microastra::cancelled(ctx)) return MA_CANCELLED;
            reduce(frames[i], small_mov, sw, sh);
            int32_t cdx = 0, cdy = 0;
            if (coarse_shift(small_ref, small_mov, sw, sh, cdx, cdy)) {
                cdx *= static_cast<int32_t>(kFactor);
                cdy *= static_cast<int32_t>(kFactor);
            } else {
                cdx = cdy = 0;
            }
            ma_registration_v1 reg{sizeof reg, MA_ABI_VERSION, 0, 0, 0, 0, 0};
            const ma_frame_v1 rv = view(ref, MA_FOCUS_MARGIN, MA_FOCUS_MARGIN, cw, ch);
            const ma_frame_v1 mv =
                view(frames[i], static_cast<uint32_t>(static_cast<int32_t>(MA_FOCUS_MARGIN) + cdx),
                     static_cast<uint32_t>(static_cast<int32_t>(MA_FOCUS_MARGIN) + cdy), cw, ch);
            const ma_status s = ma_register_translation_gray8(ctx, &rv, &mv, kRadius, &reg);
            if (s == MA_OK) {
                cdx += reg.dx;
                cdy += reg.dy;
            } else if (s == MA_AMBIGUOUS) {
                result.unaligned_mask |= 1u << i;
            } else {
                return s;
            }
            result.dx[i] = cdx;
            result.dy[i] = cdy;
        }

        // Aligned views of the output region and their windowed focus measures.
        std::vector<ma_frame_v1> aligned(count);
        std::vector<std::vector<uint64_t>> focus(count);
        for (uint32_t i = 0; i < count; ++i) {
            if (microastra::cancelled(ctx)) return MA_CANCELLED;
            aligned[i] =
                view(frames[i], static_cast<uint32_t>(static_cast<int32_t>(MA_FOCUS_BORDER) + result.dx[i]),
                     static_cast<uint32_t>(static_cast<int32_t>(MA_FOCUS_BORDER) + result.dy[i]), ow, oh);
            modified_laplacian(&aligned[i], lap);
            box_sum(lap, ow, oh, kWindow, focus[i]);
        }

        // Per-pixel sharpest frame; undetermined where no frame has enough detail.
        std::vector<uint8_t> index(n, MA_FOCUS_UNDETERMINED);
        const uint64_t window_px = static_cast<uint64_t>(2 * kWindow + 1) * (2 * kWindow + 1);
        for (size_t p = 0; p < n; ++p) {
            uint32_t best = 0;
            for (uint32_t i = 1; i < count; ++i)
                if (focus[i][p] > focus[best][p]) best = i;
            if (focus[best][p] >= kMinFocusPerPixel * window_px) index[p] = static_cast<uint8_t>(best);
        }
        // Median filter of the determined indices (5x5) to remove isolated wrong choices.
        std::vector<uint8_t> filtered(index);
        std::array<uint8_t, (2 * kMedian + 1) * (2 * kMedian + 1)> buf{};
        for (uint32_t y = 0; y < oh; ++y) {
            if (microastra::cancelled(ctx)) return MA_CANCELLED;
            for (uint32_t x = 0; x < ow; ++x) {
                const size_t p = static_cast<size_t>(y) * ow + x;
                if (index[p] == MA_FOCUS_UNDETERMINED) continue;
                size_t k = 0;
                for (uint32_t yy = y >= kMedian ? y - kMedian : 0; yy <= std::min(oh - 1, y + kMedian); ++yy)
                    for (uint32_t xx = x >= kMedian ? x - kMedian : 0; xx <= std::min(ow - 1, x + kMedian);
                         ++xx) {
                        const uint8_t v = index[static_cast<size_t>(yy) * ow + xx];
                        if (v != MA_FOCUS_UNDETERMINED) buf[k++] = v;
                    }
                std::nth_element(buf.begin(), buf.begin() + k / 2, buf.begin() + k);
                filtered[p] = buf[k / 2];
            }
        }
        // Output: the chosen frame's captured value; undetermined pixels take the reference frame.
        uint64_t undetermined = 0;
        for (uint32_t y = 0; y < oh; ++y)
            for (uint32_t x = 0; x < ow; ++x) {
                const size_t p = static_cast<size_t>(y) * ow + x;
                const uint8_t idx = filtered[p];
                const uint32_t src = idx == MA_FOCUS_UNDETERMINED ? result.reference_frame : idx;
                if (idx == MA_FOCUS_UNDETERMINED)
                    ++undetermined;
                else
                    ++result.pixels_from_frame[idx];
                out_pixels[p] = aligned[src].data[static_cast<size_t>(y) * aligned[src].row_stride_bytes + x];
            }
        if (out_index) std::copy(filtered.begin(), filtered.end(), out_index);
        result.frame_count = count;
        result.width = ow;
        result.height = oh;
        result.undetermined_pixels = undetermined;
    } catch (const std::bad_alloc &) {
        return MA_OUT_OF_MEMORY;
    }
    *info = result;
    return MA_OK;
}
