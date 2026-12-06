#include "engine_internal.h"
#include "microastra.h"
#include <limits>
#include <new>
extern "C" uint32_t ma_abi_version(void) {
    return MA_ABI_VERSION;
}
extern "C" ma_status ma_query_capabilities(uint32_t requested_abi, uint64_t *out_flags) {
    if (!out_flags) return MA_INVALID_ARGUMENT;
    *out_flags = 0;
    if (requested_abi != MA_ABI_VERSION) return MA_UNSUPPORTED;
    // One capability per line so later bundles add a line, not a reflowed expression.
    uint64_t flags = 0;
    flags |= MA_CAP_REFERENCE_SUMMARY;
    flags |= MA_CAP_GRAY8;
    flags |= MA_CAP_CPU;
    flags |= MA_CAP_REGISTRATION;
    flags |= MA_CAP_ALIGNED_STACK;
    flags |= MA_CAP_BURST_STACK;
    flags |= MA_CAP_SCALE_CALIBRATION;
    flags |= MA_CAP_FOCUS_STACK;
    flags |= MA_CAP_OBJECT_COUNT;
    flags |= MA_CAP_STAR_STACK;
    flags |= MA_CAP_SKY;
    flags |= MA_CAP_LUCKY_STACK;
    *out_flags = flags;
    return MA_OK;
}
extern "C" ma_status ma_context_create(ma_context **out) {
    if (!out) return MA_INVALID_ARGUMENT;
    *out = new (std::nothrow) ma_context;
    return *out ? MA_OK : MA_OUT_OF_MEMORY;
}
extern "C" void ma_context_destroy(ma_context *ctx) {
    delete ctx;
}
extern "C" void ma_context_cancel(ma_context *ctx) {
    if (ctx) ctx->cancelled.store(true);
}
extern "C" ma_status ma_validate_frame(const ma_frame_v1 *f) {
    if (!f || f->struct_size < sizeof(ma_frame_v1) || f->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    if (f->pixel_format != MA_FORMAT_GRAY8 ||
        (f->colour_space != MA_COLOUR_UNSPECIFIED && f->colour_space != MA_COLOUR_LINEAR_GRAY))
        return MA_UNSUPPORTED;
    if (!f->data || !f->width || !f->height || f->row_stride_bytes < f->width ||
        f->timestamp_ns < MA_TIMESTAMP_UNKNOWN || f->calibration_valid > 1)
        return MA_INVALID_ARGUMENT;
    const size_t rows = static_cast<size_t>(f->height) - 1;
    if (rows > (std::numeric_limits<size_t>::max() - f->width) / f->row_stride_bytes) return MA_OVERFLOW;
    const size_t need = rows * f->row_stride_bytes + f->width;
    if (need > f->buffer_size_bytes) return MA_BUFFER_TOO_SMALL;
    const uint64_t count = static_cast<uint64_t>(f->width) * f->height;
    if (count > std::numeric_limits<uint64_t>::max() / 255u) return MA_OVERFLOW;
    return MA_OK;
}
extern "C" ma_status ma_reference_summary(ma_context *ctx, const ma_frame_v1 *f, ma_summary_v1 *out) {
    if (!ctx || !out || out->struct_size < sizeof(ma_summary_v1) || out->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    out->pixel_count = 0;
    out->intensity_sum = 0;
    const ma_status s = ma_validate_frame(f);
    if (s != MA_OK) return s;
    uint64_t sum = 0;
    for (uint32_t y = 0; y < f->height; ++y) {
        if (ctx->cancelled.load()) return MA_CANCELLED;
        const uint8_t *row = f->data + static_cast<size_t>(y) * f->row_stride_bytes;
        for (uint32_t x = 0; x < f->width; ++x)
            sum += row[x];
    }
    if (ctx->cancelled.load()) return MA_CANCELLED;
    out->pixel_count = static_cast<uint64_t>(f->width) * f->height;
    out->intensity_sum = sum;
    return MA_OK;
}

extern "C" ma_status ma_reference_operation_status(uint32_t abi, uint32_t operation) {
    return abi == MA_ABI_VERSION && (operation == MA_REF_COMPARE_GRAY8 || operation == MA_REF_REGISTRATION)
               ? MA_OK
               : MA_UNSUPPORTED;
}
extern "C" ma_status ma_compare_gray8(ma_context *ctx, const ma_frame_v1 *a, const ma_frame_v1 *b,
                                      ma_comparison_v1 *out) {
    if (!out || out->struct_size < sizeof(ma_comparison_v1) || out->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    const ma_comparison_v1 empty{out->struct_size, out->abi_version, 0, 0, 0, 0, 0, 0, 0, 0};
    *out = empty;
    if (!ctx) return MA_INVALID_ARGUMENT;
    if (ctx->cancelled.load()) return MA_CANCELLED;
    ma_status s = ma_validate_frame(a);
    if (s != MA_OK) return s;
    s = ma_validate_frame(b);
    if (s != MA_OK) return s;
    if (a->width != b->width || a->height != b->height || a->colour_space != b->colour_space)
        return MA_INVALID_ARGUMENT;
    const uint64_t count = static_cast<uint64_t>(a->width) * a->height;
    if (count > MA_REFERENCE_MAX_PIXELS) return MA_UNSUPPORTED;
    ma_comparison_v1 result = empty;
    for (uint32_t y = 0; y < a->height; ++y) {
        if (ctx->cancelled.load()) return MA_CANCELLED;
        const auto *ar = a->data + static_cast<size_t>(y) * a->row_stride_bytes;
        const auto *br = b->data + static_cast<size_t>(y) * b->row_stride_bytes;
        for (uint32_t x = 0; x < a->width; ++x) {
            const unsigned av = ar[x], bv = br[x], diff = av > bv ? av - bv : bv - av;
            result.absolute_error_sum += diff;
            result.squared_error_sum += diff * diff;
            result.changed_pixels += diff != 0;
            result.first_zero += av == 0;
            result.first_full += av == 255;
            result.second_zero += bv == 0;
            result.second_full += bv == 255;
        }
    }
    if (ctx->cancelled.load()) return MA_CANCELLED;
    result.pixel_count = count;
    *out = result;
    return MA_OK;
}
