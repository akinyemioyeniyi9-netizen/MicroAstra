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
#define MA_CAP_REGISTRATION UINT64_C(8)
#define MA_CAP_ALIGNED_STACK UINT64_C(16)
#define MA_CAP_BURST_STACK UINT64_C(32)
#define MA_FORMAT_GRAY8 1u
#define MA_COLOUR_UNSPECIFIED 0u
#define MA_COLOUR_LINEAR_GRAY 1u
#define MA_TIMESTAMP_UNKNOWN INT64_C(-1)
typedef uint32_t ma_status;
enum {
    MA_OK = 0,
    MA_INVALID_ARGUMENT = 1,
    MA_UNSUPPORTED = 2,
    MA_OVERFLOW = 3,
    MA_BUFFER_TOO_SMALL = 4,
    MA_CANCELLED = 5,
    MA_OUT_OF_MEMORY = 6,
    MA_AMBIGUOUS = 7
};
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
ma_status ma_reference_summary(ma_context *ctx, const ma_frame_v1 *frame, ma_summary_v1 *out);
/* B5 restricted reference extension; existing ABI v1 layout unchanged.
 * B19 adds integer-translation registration and aligned mean stacking (below).
 * No optical reconstruction, RAW fusion, calibration or GPU support. */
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
/* Reports the implemented CPU operations (comparison, registration); unknown operations fail closed. */
ma_status ma_reference_operation_status(uint32_t requested_abi, uint32_t operation);
/* Same geometry and explicitly matching colour label. Raw byte-domain comparison only.
 * Caller owns both input buffers through completion; no outputs are images.
 * Output must not overlap either input. All fields reset on failure after output validation.
 * No assertion that images are aligned, calibrated, or represent ground truth. */
ma_status ma_compare_gray8(ma_context *ctx, const ma_frame_v1 *first, const ma_frame_v1 *second,
                           ma_comparison_v1 *out);
/* B19: integer-translation registration and aligned mean stacking on GRAY8 frames.
 * Ported from the B18 Python reference (validation/b18/imaging.py), which stays as the
 * test oracle. Synthetic-tested only: no claim of accuracy on real optics, no sub-pixel
 * estimate, no rotation, no calibration. Results are engineering outputs, not measurements. */
#define MA_REGISTRATION_MAX_RADIUS 4u
#define MA_STACK_MAX_FRAMES 8u
typedef struct {
    uint32_t struct_size, abi_version;
    int32_t dx, dy;          /* moving(x+dx, y+dy) best matches reference(x, y) */
    uint64_t best_sse;       /* sum of squared 8-bit differences at the best shift */
    uint64_t second_sse;     /* next-best candidate, used for the ambiguity test */
    uint64_t support_pixels; /* interior pixels compared for every candidate */
} ma_registration_v1;
/* Exhaustive search over |dx|,|dy| <= radius (1..MA_REGISTRATION_MAX_RADIUS) on the shared
 * interior [radius, size-radius). Ties break on (sse, dx, dy). Returns MA_AMBIGUOUS, with the
 * costs filled and dx=dy=0, when the best two candidates differ by no more than the fixed
 * prototype margin of 1e-5 in normalised mean squared error. Frames must share geometry and
 * colour label. All outputs reset on failure after output validation. */
ma_status ma_register_translation_gray8(ma_context *ctx, const ma_frame_v1 *reference,
                                        const ma_frame_v1 *moving, uint32_t radius, ma_registration_v1 *out);
typedef struct {
    uint32_t struct_size, abi_version;
    uint32_t frame_count, width, height; /* output geometry: input size minus 2*radius */
    int32_t dx[MA_STACK_MAX_FRAMES], dy[MA_STACK_MAX_FRAMES];
    uint32_t failed_frame; /* index of the frame that could not be registered */
} ma_stack_v1;
/* Registers frames[1..count) to frames[0], then writes the rounded (half up) mean of the
 * aligned interior to out_pixels as a tightly packed GRAY8 image. count is 2..MA_STACK_MAX_FRAMES.
 * out_pixels must hold width*height bytes and must not overlap any input.
 * Returns MA_AMBIGUOUS with failed_frame set when a frame cannot be registered. */
ma_status ma_aligned_stack_gray8(ma_context *ctx, const ma_frame_v1 *const *frames, uint32_t count,
                                 uint32_t radius, uint8_t *out_pixels, size_t out_capacity,
                                 ma_stack_v1 *info);
/* B19 burst stacking for handheld phone bursts: two-level (coarse-to-fine) integer translation.
 * Level 1: each frame is reduced by a 4x4 box mean (rounded half up) and registered to frame 0
 * with radius 4, so shifts up to 16 input pixels are found; an ambiguous coarse match counts as
 * no shift and is reported in coarse_ambiguous_mask. Level 2: frames are cropped by the coarse
 * shift (MA_BURST_MARGIN on every side of the reference) and passed to ma_aligned_stack_gray8
 * with radius 4. Output is width-2*(MA_BURST_MARGIN+4) by height-2*(MA_BURST_MARGIN+4).
 * Translation only: no rotation, no sub-pixel estimate, no colour, no calibration. Engineering
 * output, not a measurement. Frames must be at least MA_BURST_MIN_SIZE on each side. */
#define MA_BURST_FACTOR 4u
#define MA_BURST_MARGIN 16u
#define MA_BURST_BORDER 20u
#define MA_BURST_MIN_SIZE 64u
typedef struct {
    uint32_t struct_size, abi_version;
    uint32_t frame_count, width, height;                                    /* output geometry */
    int32_t dx[MA_STACK_MAX_FRAMES], dy[MA_STACK_MAX_FRAMES];               /* total shift, input pixels */
    int32_t coarse_dx[MA_STACK_MAX_FRAMES], coarse_dy[MA_STACK_MAX_FRAMES]; /* level-1 part */
    uint32_t coarse_ambiguous_mask; /* bit i: frame i had no unambiguous coarse match */
    uint32_t failed_frame;          /* frame that could not be registered at level 2 */
} ma_burst_v1;
ma_status ma_burst_stack_gray8(ma_context *ctx, const ma_frame_v1 *const *frames, uint32_t count,
                               uint8_t *out_pixels, size_t out_capacity, ma_burst_v1 *info);
#ifdef __cplusplus
}
#endif
#endif
