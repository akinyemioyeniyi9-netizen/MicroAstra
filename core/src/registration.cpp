// B19 integer-translation registration and aligned mean stacking for GRAY8 frames.
// Port of validation/b18/imaging.py (register, aligned_stack); the Python module is the
// test oracle (validation/b18/test_engine_parity.py). Synthetic-tested only.
#include "engine_internal.h"
#include "microastra.h"

#include <array>
#include <cstdint>
#include <limits>

namespace {

struct Candidate {
    uint64_t sse;
    int32_t dx;
    int32_t dy;
};

// Same ordering as the Python reference: sort by (mse, dx, dy).
bool before(const Candidate &a, const Candidate &b) {
    if (a.sse != b.sse) return a.sse < b.sse;
    if (a.dx != b.dx) return a.dx < b.dx;
    return a.dy < b.dy;
}

const uint8_t *pixel_row(const ma_frame_v1 *f, uint32_t y) {
    return f->data + static_cast<size_t>(y) * f->row_stride_bytes;
}

ma_status check_pair(const ma_frame_v1 *a, const ma_frame_v1 *b, uint32_t radius) {
    ma_status s = ma_validate_frame(a);
    if (s != MA_OK) return s;
    s = ma_validate_frame(b);
    if (s != MA_OK) return s;
    if (a->width != b->width || a->height != b->height || a->colour_space != b->colour_space)
        return MA_INVALID_ARGUMENT;
    if (static_cast<uint64_t>(a->width) * a->height > MA_REFERENCE_MAX_PIXELS) return MA_UNSUPPORTED;
    if (radius < 1 || radius > MA_REGISTRATION_MAX_RADIUS) return MA_INVALID_ARGUMENT;
    const uint32_t smallest = a->width < a->height ? a->width : a->height;
    if (smallest <= 2 * radius + 2) return MA_INVALID_ARGUMENT;
    return MA_OK;
}

// Registration without output-struct handling; shared by the public entry points.
ma_status register_pair(ma_context *ctx, const ma_frame_v1 *ref, const ma_frame_v1 *mov,
                        uint32_t radius, ma_registration_v1 *result) {
    const int32_t r = static_cast<int32_t>(radius);
    const uint32_t x0 = radius, x1 = ref->width - radius;
    const uint32_t y0 = radius, y1 = ref->height - radius;
    const uint64_t support = static_cast<uint64_t>(x1 - x0) * (y1 - y0);
    Candidate best{std::numeric_limits<uint64_t>::max(), 0, 0};
    Candidate second = best;
    for (int32_t dy = -r; dy <= r; ++dy) {
        for (int32_t dx = -r; dx <= r; ++dx) {
            uint64_t sse = 0;
            for (uint32_t y = y0; y < y1; ++y) {
                if (microastra::cancelled(ctx)) return MA_CANCELLED;
                const uint8_t *a = pixel_row(ref, y);
                const uint8_t *b = pixel_row(mov, static_cast<uint32_t>(static_cast<int32_t>(y) + dy));
                for (uint32_t x = x0; x < x1; ++x) {
                    const int32_t d = static_cast<int32_t>(a[x]) -
                                      static_cast<int32_t>(b[static_cast<int32_t>(x) + dx]);
                    sse += static_cast<uint64_t>(d * d);
                }
            }
            const Candidate c{sse, dx, dy};
            if (before(c, best)) {
                second = best;
                best = c;
            } else if (before(c, second)) {
                second = c;
            }
        }
    }
    result->best_sse = best.sse;
    result->second_sse = second.sse;
    result->support_pixels = support;
    // Python: second_mse - first_mse <= 1e-5 with intensities scaled to [0,1].
    // In 8-bit units: (second - best) / (65025 * support) <= 1e-5.
    if ((second.sse - best.sse) * UINT64_C(100000) <= UINT64_C(65025) * support) {
        result->dx = 0;
        result->dy = 0;
        return MA_AMBIGUOUS;
    }
    result->dx = best.dx;
    result->dy = best.dy;
    return MA_OK;
}

}  // namespace

extern "C" ma_status ma_register_translation_gray8(ma_context *ctx, const ma_frame_v1 *reference,
                                                   const ma_frame_v1 *moving, uint32_t radius,
                                                   ma_registration_v1 *out) {
    if (!out || out->struct_size < sizeof(ma_registration_v1) || out->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    const ma_registration_v1 empty{out->struct_size, out->abi_version, 0, 0, 0, 0, 0};
    *out = empty;
    if (!ctx) return MA_INVALID_ARGUMENT;
    if (microastra::cancelled(ctx)) return MA_CANCELLED;
    const ma_status s = check_pair(reference, moving, radius);
    if (s != MA_OK) return s;
    ma_registration_v1 result = empty;
    const ma_status r = register_pair(ctx, reference, moving, radius, &result);
    if (r == MA_CANCELLED) return r;
    *out = result;
    return r;
}

extern "C" ma_status ma_aligned_stack_gray8(ma_context *ctx, const ma_frame_v1 *const *frames,
                                            uint32_t count, uint32_t radius, uint8_t *out_pixels,
                                            size_t out_capacity, ma_stack_v1 *info) {
    if (!info || info->struct_size < sizeof(ma_stack_v1) || info->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    ma_stack_v1 empty{};
    empty.struct_size = info->struct_size;
    empty.abi_version = info->abi_version;
    *info = empty;
    if (!ctx || !frames || !out_pixels || count < 2 || count > MA_STACK_MAX_FRAMES)
        return MA_INVALID_ARGUMENT;
    if (microastra::cancelled(ctx)) return MA_CANCELLED;
    for (uint32_t i = 1; i < count; ++i) {
        const ma_status s = check_pair(frames[0], frames[i], radius);
        if (s != MA_OK) return s;
    }
    const ma_frame_v1 *ref = frames[0];
    const uint32_t width = ref->width - 2 * radius, height = ref->height - 2 * radius;
    const size_t needed = static_cast<size_t>(width) * height;
    if (out_capacity < needed) return MA_BUFFER_TOO_SMALL;
    // Reject output that overlaps any input buffer.
    const auto out_begin = reinterpret_cast<uintptr_t>(out_pixels);
    const auto out_end = out_begin + needed;
    for (uint32_t i = 0; i < count; ++i) {
        const auto in_begin = reinterpret_cast<uintptr_t>(frames[i]->data);
        const auto in_end = in_begin + frames[i]->buffer_size_bytes;
        if (out_begin < in_end && in_begin < out_end) return MA_INVALID_ARGUMENT;
    }
    ma_stack_v1 result = empty;
    result.frame_count = count;
    result.width = width;
    result.height = height;
    for (uint32_t i = 1; i < count; ++i) {
        ma_registration_v1 reg{sizeof reg, MA_ABI_VERSION, 0, 0, 0, 0, 0};
        const ma_status s = register_pair(ctx, ref, frames[i], radius, &reg);
        if (s == MA_AMBIGUOUS) {
            info->failed_frame = i;
            return s;
        }
        if (s != MA_OK) return s;
        result.dx[i] = reg.dx;
        result.dy[i] = reg.dy;
    }
    for (uint32_t y = 0; y < height; ++y) {
        if (microastra::cancelled(ctx)) return MA_CANCELLED;
        for (uint32_t x = 0; x < width; ++x) {
            uint32_t sum = 0;
            for (uint32_t i = 0; i < count; ++i) {
                const uint32_t sy = static_cast<uint32_t>(static_cast<int32_t>(y + radius) + result.dy[i]);
                const uint32_t sx = static_cast<uint32_t>(static_cast<int32_t>(x + radius) + result.dx[i]);
                sum += pixel_row(frames[i], sy)[sx];
            }
            out_pixels[static_cast<size_t>(y) * width + x] =
                static_cast<uint8_t>((2 * sum + count) / (2 * count));
        }
    }
    *info = result;
    return MA_OK;
}
