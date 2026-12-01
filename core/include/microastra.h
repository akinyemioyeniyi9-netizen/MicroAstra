#ifndef MICROASTRA_H
#define MICROASTRA_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define MA_ABI_VERSION 1u
#define MA_CAP_REFERENCE_SUMMARY UINT64_C(1)
#define MA_CAP_GRAY8 UINT64_C(2)
#define MA_CAP_CPU UINT64_C(4)
#define MA_FORMAT_GRAY8 1u
#define MA_COLOUR_UNSPECIFIED 0u
#define MA_COLOUR_LINEAR_GRAY 1u
#define MA_TIMESTAMP_UNKNOWN INT64_C(-1)
typedef uint32_t ma_status;
enum { MA_OK=0, MA_INVALID_ARGUMENT=1, MA_UNSUPPORTED=2, MA_OVERFLOW=3, MA_BUFFER_TOO_SMALL=4, MA_CANCELLED=5, MA_OUT_OF_MEMORY=6 };
typedef struct ma_context ma_context;
typedef struct {
    uint32_t struct_size, abi_version, width, height, pixel_format, colour_space;
    size_t row_stride_bytes, buffer_size_bytes;
    const uint8_t *data;
    int64_t timestamp_ns;
    uint32_t calibration_valid;
} ma_frame_v1;
typedef struct {
    uint32_t struct_size, abi_version;
    uint64_t pixel_count;
    uint64_t intensity_sum;
} ma_summary_v1;
/* Only a synthetic/reference byte summary, not scientific imaging or calibration. */
uint32_t ma_abi_version(void);
/* Only explicitly returned capabilities are available. No camera, GPU or AI claims. */
ma_status ma_query_capabilities(uint32_t requested_abi, uint64_t *out_flags);
ma_status ma_context_create(ma_context **out);
void ma_context_destroy(ma_context *ctx);
void ma_context_cancel(ma_context *ctx);
ma_status ma_validate_frame(const ma_frame_v1 *frame);
ma_status ma_reference_summary(ma_context *ctx,const ma_frame_v1 *frame,ma_summary_v1 *out);
/* B5 restricted reference extension; existing ABI v1 layout and flags unchanged.
 * No optical reconstruction, registration, fusion, calibration or GPU support. */
#define MA_REFERENCE_MAX_PIXELS UINT64_C(2073600)
#define MA_REF_COMPARE_GRAY8 1u
#define MA_REF_REGISTRATION 2u
#define MA_REF_RAW_FUSION 3u
#define MA_REF_DENOISE 4u
#define MA_REF_DECONVOLUTION 5u
#define MA_REF_SUPER_RESOLUTION 6u
#define MA_REF_GPU 7u
#define MA_REF_ADAPTIVE_CAPTURE 8u
typedef struct {
    uint32_t struct_size, abi_version;
    uint64_t pixel_count, absolute_error_sum, squared_error_sum;
    uint64_t changed_pixels, first_zero, first_full, second_zero, second_full;
} ma_comparison_v1;
/* Reports only the permitted CPU comparison operation; unknown operations fail closed. */
ma_status ma_reference_operation_status(uint32_t requested_abi, uint32_t operation);
/* Same geometry and explicitly matching colour label. Raw byte-domain comparison only.
 * Caller owns both input buffers through completion; no outputs are images.
 * Output must not overlap either input. All fields reset on failure after output validation.
 * No assertion that images are aligned, calibrated, or represent ground truth. */
ma_status ma_compare_gray8(ma_context *ctx,const ma_frame_v1 *first,const ma_frame_v1 *second,ma_comparison_v1 *out);
#ifdef __cplusplus
}
#endif
#endif
