#include "microastra.h"
#include <stdio.h>
#include <string.h>
#define CHECK(x)                                               \
    do {                                                       \
        if (!(x)) {                                            \
            fprintf(stderr, "Failure %d: %s\n", __LINE__, #x); \
            return 1;                                          \
        }                                                      \
    } while (0)
int main(void) {
    ma_context *ctx = NULL;
    CHECK(ma_context_create(&ctx) == MA_OK);
    CHECK(ma_reference_operation_status(1, MA_REF_COMPARE_GRAY8) == MA_OK);
    CHECK(ma_reference_operation_status(1, MA_REF_REGISTRATION) == MA_OK);
    for (uint32_t op = MA_REF_RAW_FUSION; op <= MA_REF_ADAPTIVE_CAPTURE; op++)
        CHECK(ma_reference_operation_status(1, op) == MA_UNSUPPORTED);
    CHECK(ma_reference_operation_status(2, MA_REF_COMPARE_GRAY8) == MA_UNSUPPORTED);
    CHECK(ma_reference_operation_status(1, 999) == MA_UNSUPPORTED);
    const uint8_t a[] = {0, 10, 199, 255, 100}, b[] = {0, 12, 88, 250, 98};
    ma_frame_v1 af = {
        sizeof af, 1, 2, 2, MA_FORMAT_GRAY8, MA_COLOUR_LINEAR_GRAY, 3, sizeof a, a, MA_TIMESTAMP_UNKNOWN, 0};
    ma_frame_v1 bf = af;
    bf.data = b;
    ma_comparison_v1 o = {sizeof o, 1, 0, 0, 0, 0, 0, 0, 0, 0};
    CHECK(ma_compare_gray8(ctx, &af, &af, &o) == MA_OK && o.pixel_count == 4 && o.changed_pixels == 0 &&
          o.squared_error_sum == 0 && o.absolute_error_sum == 0);
    CHECK(ma_compare_gray8(ctx, &af, &bf, &o) == MA_OK && o.pixel_count == 4 && o.absolute_error_sum == 9 &&
          o.squared_error_sum == 33 && o.changed_pixels == 3);
    CHECK(o.first_zero == 1 && o.first_full == 1 && o.second_zero == 1 && o.second_full == 0);
    CHECK(memcmp(a, (const uint8_t[]){0, 10, 199, 255, 100}, 5) == 0);
    bf.buffer_size_bytes = 4;
    CHECK(ma_compare_gray8(ctx, &af, &bf, &o) == MA_BUFFER_TOO_SMALL && o.pixel_count == 0 &&
          o.squared_error_sum == 0);
    bf.buffer_size_bytes = 5;
    bf.colour_space = MA_COLOUR_UNSPECIFIED;
    CHECK(ma_compare_gray8(ctx, &af, &bf, &o) == MA_INVALID_ARGUMENT && o.changed_pixels == 0);
    bf.colour_space = MA_COLOUR_LINEAR_GRAY;
    bf.width = 1;
    CHECK(ma_compare_gray8(ctx, &af, &bf, &o) == MA_INVALID_ARGUMENT);
    bf = af;
    bf.pixel_format = 99;
    CHECK(ma_compare_gray8(ctx, &af, &bf, &o) == MA_UNSUPPORTED);
    bf = af;
    af.width = bf.width = 2073601;
    af.height = bf.height = 1;
    af.row_stride_bytes = bf.row_stride_bytes = 2073601;
    af.buffer_size_bytes = bf.buffer_size_bytes = 2073601;
    CHECK(ma_compare_gray8(ctx, &af, &bf, &o) == MA_UNSUPPORTED && o.pixel_count == 0);
    af.width = bf.width = 2;
    af.height = bf.height = 2;
    af.row_stride_bytes = bf.row_stride_bytes = 3;
    af.buffer_size_bytes = bf.buffer_size_bytes = 5;
    ma_context_cancel(ctx);
    CHECK(ma_compare_gray8(ctx, &af, &bf, &o) == MA_CANCELLED && o.pixel_count == 0);
    ma_context_destroy(ctx);
    puts("Restricted reference comparison contract: passed");
    return 0;
}
