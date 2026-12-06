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
/* B20 microscope scale calibration, calibrated length and scale bar (core/src/measurement.cpp).
 * The scale is measured from an image of a periodic known-pitch target (ruler or stage
 * micrometer): the caller gives the target's pitch and a segment drawn across its graduations;
 * the engine measures the graduation period in pixels by autocorrelation, corrects small segment
 * tilt (+/-12 degrees) and fits graduation positions by least squares. Never derived from zoom.
 * A calibration applies only to the camera, zoom, focus and resolution it was measured at; the
 * apps enforce that binding. Uncertainties are standard (k=1), first-order propagated, and are
 * engineering estimates until validated against independent references on a device. */
#define MA_CAP_SCALE_CALIBRATION UINT64_C(64)
#define MA_MEASURE_MAX_PIXELS UINT64_C(16777216)
#define MA_SCALE_MIN_SEGMENT_PX 32.0
#define MA_SCALE_MAX_SEGMENT_PX 4096.0
#define MA_SCALE_MIN_PERIOD_PX 3.0
typedef struct {
    uint32_t struct_size, abi_version;
    double x0, y0, x1, y1;    /* segment across the graduations, pixel centres */
    uint32_t band_half_width; /* perpendicular averaging, 0..16 pixels each side */
    double pitch_um;          /* physical graduation pitch of the target, micrometres */
    double pitch_u_um;        /* standard uncertainty of that pitch (target specification) */
} ma_scale_request_v1;
typedef struct {
    uint32_t struct_size, abi_version;
    double period_px, period_u_px; /* graduation period and its standard uncertainty */
    double um_per_px, um_per_px_u; /* scale and its standard uncertainty */
    double correlation;            /* autocorrelation peak, 0..1 */
    double angle_correction_deg;   /* applied tilt correction relative to the drawn segment */
    double residual_rms_px;        /* graduation-position regression residual */
    uint32_t graduations;          /* graduations used in the regression */
} ma_scale_calibration_v1;
/* MA_AMBIGUOUS when no clear periodic structure, fewer than 5 graduations, or an irregular fit;
 * diagnostic fields are still filled where computed. Segment endpoints must lie in the frame and
 * its length must be 32..4096 pixels. */
ma_status ma_calibrate_scale_gray8(ma_context *ctx, const ma_frame_v1 *frame,
                                   const ma_scale_request_v1 *request, ma_scale_calibration_v1 *out);
typedef struct {
    uint32_t struct_size, abi_version;
    double length_px, length_um, length_u_um; /* standard uncertainty, k=1 */
} ma_length_v1;
/* Length between two image points with endpoint placement uncertainty point_u_px (each axis). */
ma_status ma_measure_length(const ma_scale_calibration_v1 *calibration, double x0, double y0, double x1,
                            double y1, double point_u_px, ma_length_v1 *out);
typedef struct {
    uint32_t struct_size, abi_version;
    double length_um, length_px;
} ma_scale_bar_v1;
/* Largest 1/2/5 x 10^k micrometre bar not longer than target_fraction (0.05..0.5) of the width. */
ma_status ma_scale_bar(double um_per_px, uint32_t image_width_px, double target_fraction,
                       ma_scale_bar_v1 *out);
/* B21 focus stacking (extended depth of field), core/src/focus_stack.cpp. Frames of the same scene
 * at different focus distances are aligned by integer translation (up to MA_FOCUS_MARGIN+4 px) to
 * the frame with the most detail; each output pixel is the captured value from the frame that is
 * sharpest there (windowed modified Laplacian, 5x5 median-filtered choice). out_index (optional)
 * receives the chosen frame per pixel, or MA_FOCUS_UNDETERMINED where no frame had enough detail
 * (those pixels take the reference frame's value). Output is width-2*MA_FOCUS_BORDER by
 * height-2*MA_FOCUS_BORDER. Translation only: no focus-breathing (scale) or rotation correction;
 * nothing is synthesised. The index is a relative focus order, not a calibrated depth. */
#define MA_CAP_FOCUS_STACK UINT64_C(128)
#define MA_FOCUS_MAX_FRAMES 16u
#define MA_FOCUS_MARGIN 16u
#define MA_FOCUS_BORDER 20u
#define MA_FOCUS_MIN_SIZE 96u
#define MA_FOCUS_UNDETERMINED 255u
typedef struct {
    uint32_t struct_size, abi_version;
    uint32_t frame_count, width, height;
    uint32_t reference_frame;                                 /* frame the others were aligned to */
    int32_t dx[MA_FOCUS_MAX_FRAMES], dy[MA_FOCUS_MAX_FRAMES]; /* frame(x+dx, y+dy) ~ reference(x, y) */
    uint32_t unaligned_mask; /* bit i: alignment of frame i was ambiguous (shift 0 used) */
    uint64_t pixels_from_frame[MA_FOCUS_MAX_FRAMES];
    uint64_t undetermined_pixels;
} ma_focus_stack_v1;
ma_status ma_focus_stack_gray8(ma_context *ctx, const ma_frame_v1 *const *frames, uint32_t count,
                               uint8_t *out_pixels, uint8_t *out_index, size_t out_capacity,
                               ma_focus_stack_v1 *info);
/* B22 counting of resolved objects (core/src/counting.cpp). The background is flattened (box mean,
 * half-size 32 px), the image is split by Otsu's threshold, 8-connected components are labelled and
 * measured. Components touching the frame edge are not counted (partial). Components smaller than
 * min_area_px are "unresolved" and not counted; components larger than 3x the median counted area,
 * or elongated (axis ratio > 1.5), are "possible clumps" of touching objects,
 * which widens the reported count to a range (elongated single objects are therefore reported as
 * possible clumps: conservative). Returns
 * MA_AMBIGUOUS (abstains) when there is no clear two-class split (separability < 0.5), nothing is
 * counted, unresolved objects outnumber counted ones, or clumps exceed 20 % of counted objects.
 * Counting is of image regions; it is not identification, and no biological or medical claim. */
#define MA_CAP_OBJECT_COUNT UINT64_C(256)
#define MA_COUNT_POLARITY_AUTO 0u
#define MA_COUNT_POLARITY_DARK 1u
#define MA_COUNT_POLARITY_BRIGHT 2u
#define MA_OBJECT_COUNTED 1u
#define MA_OBJECT_CLUMP 2u
#define MA_OBJECT_UNRESOLVED 4u
#define MA_OBJECT_EDGE 8u
typedef struct {
    double cx, cy;           /* centroid, pixels */
    uint32_t area_px;        /* pixel count */
    uint32_t flags;          /* MA_OBJECT_* */
    uint32_t x0, y0, x1, y1; /* inclusive bounding box */
} ma_object_v1;
typedef struct {
    uint32_t struct_size, abi_version;
    uint32_t polarity;              /* polarity used (DARK or BRIGHT) */
    uint32_t threshold;             /* on the flattened image, 0..255 */
    double separability;            /* Otsu between-class / total variance, 0..1 */
    uint32_t counted;               /* resolved, separate, not at the edge */
    uint32_t clumps;                /* counted components that look like touching objects */
    uint32_t count_low, count_high; /* count range allowing clumps to hold several objects */
    uint32_t unresolved, edge;
    double median_area_px;
    uint32_t objects_written; /* entries written to out_objects (at most capacity) */
    uint32_t objects_total;   /* all components found */
} ma_count_v1;
ma_status ma_count_objects_gray8(ma_context *ctx, const ma_frame_v1 *frame, uint32_t polarity,
                                 uint32_t min_area_px, ma_object_v1 *out_objects, uint32_t capacity,
                                 ma_count_v1 *info);
/* B23 star alignment, stacking and angular separation (core/src/star_stack.cpp).
 * Stars are local maxima at least max(5 sigma, 8) above a local box-mean background (sigma from the
 * median absolute deviation), measured by intensity-weighted centroid in a 7x7 window. Frames are
 * aligned to a reference frame (of the three with the most stars, the one most frames align to) by a rigid
 * transform (rotation + translation, no scale) found by matching star-pair distances among the 20 brightest
 * stars and refined by least squares; a frame is aligned only with at least 5 matched stars and an
 * unambiguous best transform. Aligned frames are resampled (bilinear) and averaged; output has the reference
 * frame's size. Returns MA_AMBIGUOUS when fewer than two frames (including the reference) align.
 * Synthetic-tested; no optical, astrometric or limiting-magnitude claim. */
#define MA_CAP_STAR_STACK UINT64_C(512)
#define MA_STAR_MAX_FRAMES 32u
#define MA_STAR_MIN_SIZE 64u
#define MA_STAR_MIN_MATCHES 5u
typedef struct {
    double x, y;    /* centroid, pixels */
    double flux;    /* background-subtracted sum in the 7x7 window */
    double peak;    /* background-subtracted maximum */
    double fwhm_px; /* from the second moment, Gaussian equivalent */
} ma_star_v1;
typedef struct {
    uint32_t struct_size, abi_version;
    double noise;           /* robust background noise (sigma) */
    double threshold;       /* detection threshold above background */
    uint32_t stars_written; /* entries written (brightest first, at most capacity) */
    uint32_t stars_total;
} ma_star_list_v1;
ma_status ma_detect_stars_gray8(ma_context *ctx, const ma_frame_v1 *frame, ma_star_v1 *out_stars,
                                uint32_t capacity, ma_star_list_v1 *info);
typedef struct {
    uint32_t struct_size, abi_version;
    uint32_t frame_count, width, height;
    uint32_t reference_frame; /* frame the others were aligned to */
    uint32_t aligned_mask;    /* bit i: frame i was aligned and stacked (reference included) */
    /* frame i to reference: x' = cos(a) x - sin(a) y + dx, y' = sin(a) x + cos(a) y + dy */
    double angle_deg[MA_STAR_MAX_FRAMES], dx[MA_STAR_MAX_FRAMES], dy[MA_STAR_MAX_FRAMES];
    uint32_t matched[MA_STAR_MAX_FRAMES];   /* stars matched to the reference */
    double residual_px[MA_STAR_MAX_FRAMES]; /* rms residual of matched stars */
    uint32_t stars_reference;               /* stars detected in the reference */
    uint32_t min_coverage;                  /* fewest aligned frames contributing to any output pixel */
} ma_star_stack_v1;
ma_status ma_star_stack_gray8(ma_context *ctx, const ma_frame_v1 *const *frames, uint32_t count,
                              uint8_t *out_pixels, size_t out_capacity, ma_star_stack_v1 *info);
typedef struct {
    uint32_t struct_size, abi_version;
    double fx, fy, cx, cy; /* pinhole intrinsics in pixels of the analysed image */
    double focal_u_rel;    /* relative standard uncertainty of fx and fy */
} ma_intrinsics_v1;
typedef struct {
    uint32_t struct_size, abi_version;
    double angle_deg, angle_u_deg; /* standard uncertainty, k=1 */
} ma_angle_v1;
/* Angle between the viewing rays through two image points (pinhole model, no distortion), with
 * first-order uncertainty from point placement (point_u_px per axis) and focal_u_rel. */
ma_status ma_angular_separation(const ma_intrinsics_v1 *intrinsics, double x0, double y0, double x1,
                                double y1, double point_u_px, ma_angle_v1 *out);
/* B25 offline sky positions and pointing identification (Sun, Moon, planets, bright stars). Low-precision
 * analytic ephemerides: Sun and planets from mean elements, Moon from its main periodic terms, stars from a
 * J2000 catalogue precessed to date. Geometric altitude (no refraction), UTC input with a fixed TT-UTC
 * of 69.2 s. Checked against an independent ephemeris (validation/b25); no astrometric claim. */
#define MA_CAP_SKY UINT64_C(1024)
#define MA_SKY_SUN 0
#define MA_SKY_MOON 1
#define MA_SKY_MERCURY 2
#define MA_SKY_VENUS 3
#define MA_SKY_MARS 4
#define MA_SKY_JUPITER 5
#define MA_SKY_SATURN 6
#define MA_SKY_URANUS 7
#define MA_SKY_NEPTUNE 8
#define MA_SKY_STAR 9 /* kind of a catalogue star; its id is the Hipparcos number */
typedef struct {
    uint32_t struct_size, abi_version;
    double latitude_deg;  /* geodetic, north positive */
    double longitude_deg; /* east positive */
} ma_observer_v1;
typedef struct {
    uint32_t struct_size, abi_version;
    int32_t kind;           /* MA_SKY_SUN ... MA_SKY_NEPTUNE, or MA_SKY_STAR */
    int32_t id;             /* body number, or Hipparcos number for a star */
    int32_t catalogue;      /* index for ma_sky_star_name, -1 for bodies */
    double ra_deg, dec_deg; /* equatorial, equinox of date (topocentric for the Moon) */
    double azimuth_deg;     /* from north through east */
    double altitude_deg;    /* geometric */
    double magnitude;       /* visual; catalogue value for stars */
    double distance_au;     /* 0 for stars */
    double separation_deg;  /* from the pointing direction in ma_sky_identify, else 0 */
} ma_sky_object_v1;
/* One body (MA_SKY_SUN ... MA_SKY_NEPTUNE) at unix_seconds (UTC) for the observer. */
ma_status ma_sky_body(int32_t body, double unix_seconds, const ma_observer_v1 *observer,
                      ma_sky_object_v1 *out);
/* Number of catalogue stars, and the UTF-8 name of one (proper name, Bayer or Flamsteed designation, or HIP
 * n). */
uint32_t ma_sky_catalogue_size(void);
ma_status ma_sky_star_name(int32_t catalogue, char *out, uint32_t capacity);
/* Every object at or above min_altitude_deg and at or below max_magnitude, brightest first (the Sun included
 * when up). Writes at most capacity entries; *total is the number that qualified. */
ma_status ma_sky_objects(double unix_seconds, const ma_observer_v1 *observer, double min_altitude_deg,
                         double max_magnitude, ma_sky_object_v1 *out, uint32_t capacity, uint32_t *total);
typedef struct {
    uint32_t struct_size, abi_version;
    uint32_t candidates_written, candidates_total;
    int32_t identified;        /* index into the candidates, or -1 when the engine abstains */
    int32_t sun_warning;       /* 1 when the Sun is up within radius + 15 degrees of the pointing direction */
    double sun_separation_deg; /* from the pointing direction; 180 when the Sun is down */
} ma_sky_identification_v1;
/* Objects up (altitude >= -1 deg) and at or below magnitude 4.5 within radius_deg of the pointing direction,
 * brightest first. Identifies the brightest only when radius_deg <= 20, it is the sole candidate or at least
 * 1 magnitude brighter than the next, and the Sun is neither a candidate nor within radius + 15 degrees;
 * otherwise abstains (identified = -1). radius_deg must be 1..45 and should cover the pointing uncertainty.
 */
ma_status ma_sky_identify(double unix_seconds, const ma_observer_v1 *observer, double azimuth_deg,
                          double altitude_deg, double radius_deg, ma_sky_object_v1 *candidates,
                          uint32_t capacity, ma_sky_identification_v1 *info);
/* B26 lucky imaging (core/src/lucky.cpp): rank frames of a bright target (planet, Moon) by sharpness, keep
 * the sharpest share, align them to the sharpest frame by translation and average them. Sharpness is the mean
 * squared Laplacian of the 2x2-binned frame divided by its squared mean brightness, so a uniformly brighter
 * frame does not score higher. Alignment: a coarse search on 4x reduced frames (up to 48 px, for a target
 * drifting across an untracked view) then a fine search of +/-3 px; a frame whose match is ambiguous is left
 * out. Noise is the Immerkaer (1996) estimate, in 8-bit levels, over the output region of the reference frame
 * and of the stack. Translation only: no rotation, no de-rotation, no sub-pixel estimate, no deconvolution.
 * Synthetic-tested (validation/b26); engineering output, not a measurement. */
#define MA_CAP_LUCKY_STACK UINT64_C(2048)
#define MA_LUCKY_MAX_FRAMES 32u
#define MA_LUCKY_MIN_SIZE 160u
#define MA_LUCKY_MARGIN 52u /* output is input size minus 2*margin on each axis */
#define MA_LUCKY_MIN_KEEP_PERCENT 10u
typedef struct {
    uint32_t struct_size, abi_version;
    uint32_t frame_count, width, height; /* output geometry */
    uint32_t reference_frame;            /* sharpest frame */
    uint32_t selected_mask;              /* frames in the sharpest share */
    uint32_t stacked_mask;               /* selected frames that aligned and were averaged */
    double sharpness[MA_LUCKY_MAX_FRAMES];
    int32_t dx[MA_LUCKY_MAX_FRAMES], dy[MA_LUCKY_MAX_FRAMES]; /* frame(x+dx, y+dy) matches reference(x, y) */
    double reference_noise, stack_noise;                      /* Immerkaer sigma, 8-bit levels */
} ma_lucky_v1;
/* count is 2..MA_LUCKY_MAX_FRAMES; keep_percent is MA_LUCKY_MIN_KEEP_PERCENT..100 and selects
 * max(2, ceil(count*keep_percent/100)) frames (ties keep the earlier frame). Frames share geometry and colour
 * label and are at least MA_LUCKY_MIN_SIZE on each side. out_pixels holds width*height bytes (rounded half-up
 * mean) and must not overlap an input. Returns MA_AMBIGUOUS when fewer than two frames align or the reference
 * frame has no detail (sharpness 0); sharpness, masks and reference are then still reported. Other failures
 * reset all outputs after output validation. */
ma_status ma_lucky_stack_gray8(ma_context *ctx, const ma_frame_v1 *const *frames, uint32_t count,
                               uint32_t keep_percent, uint8_t *out_pixels, size_t out_capacity,
                               ma_lucky_v1 *info);
#ifdef __cplusplus
}
#endif
#endif
