#include "microastra.h"
#include <stdio.h>
#define CHECK(x)                                                    \
    do {                                                            \
        if (!(x)) {                                                 \
            fprintf(stderr, "Failure line %d: %s\n", __LINE__, #x); \
            return 1;                                               \
        }                                                           \
    } while (0)
int main(void) {
    const uint8_t bytes[] = {1, 2, 99, 3, 4};
    ma_frame_v1 f = {sizeof f,        MA_ABI_VERSION,        2, 2,
                     MA_FORMAT_GRAY8, MA_COLOUR_LINEAR_GRAY, 3, sizeof bytes,
                     bytes,           MA_TIMESTAMP_UNKNOWN,  0};
    ma_summary_v1 out = {sizeof out, MA_ABI_VERSION, 0, 0};
    ma_context *ctx = NULL;
    CHECK(ma_abi_version() == 1);
    uint64_t flags = 0;
    CHECK(ma_query_capabilities(1, &flags) == MA_OK && flags == 4095);
    CHECK(ma_query_capabilities(2, &flags) == MA_UNSUPPORTED && flags == 0);
    CHECK(ma_query_capabilities(1, NULL) == MA_INVALID_ARGUMENT);
    CHECK(ma_context_create(NULL) == MA_INVALID_ARGUMENT);
    CHECK(ma_context_create(&ctx) == MA_OK && ctx);
    CHECK(ma_validate_frame(NULL) == MA_INVALID_ARGUMENT);
    CHECK(ma_validate_frame(&f) == MA_OK);
    CHECK(ma_reference_summary(ctx, &f, &out) == MA_OK && out.pixel_count == 4 && out.intensity_sum == 10);
    f.buffer_size_bytes = 4;
    CHECK(ma_validate_frame(&f) == MA_BUFFER_TOO_SMALL);
    f.buffer_size_bytes = 5;
    f.row_stride_bytes = 1;
    CHECK(ma_validate_frame(&f) == MA_INVALID_ARGUMENT);
    f.row_stride_bytes = 3;
    f.pixel_format = 99;
    CHECK(ma_validate_frame(&f) == MA_UNSUPPORTED);
    f.pixel_format = MA_FORMAT_GRAY8;
    f.abi_version = 2;
    CHECK(ma_validate_frame(&f) == MA_INVALID_ARGUMENT);
    f.abi_version = 1;
    f.width = 0;
    CHECK(ma_validate_frame(&f) == MA_INVALID_ARGUMENT);
    f.width = 2;
    f.timestamp_ns = -2;
    CHECK(ma_validate_frame(&f) == MA_INVALID_ARGUMENT);
    f.timestamp_ns = -1;
    f.calibration_valid = 2;
    CHECK(ma_validate_frame(&f) == MA_INVALID_ARGUMENT);
    f.calibration_valid = 0;
    f.row_stride_bytes = SIZE_MAX;
    CHECK(ma_validate_frame(&f) == MA_OVERFLOW);
    f.row_stride_bytes = 3;
    f.struct_size = 0;
    CHECK(ma_validate_frame(&f) == MA_INVALID_ARGUMENT);
    f.struct_size = sizeof f;
    out.abi_version = 2;
    CHECK(ma_reference_summary(ctx, &f, &out) == MA_INVALID_ARGUMENT);
    out.abi_version = 1;
    ma_context_cancel(ctx);
    CHECK(ma_reference_summary(ctx, &f, &out) == MA_CANCELLED && out.pixel_count == 0 &&
          out.intensity_sum == 0);
    ma_context_destroy(ctx);
    ma_context_destroy(NULL);
    puts("Foundation contract checks passed");
    return 0;
}
