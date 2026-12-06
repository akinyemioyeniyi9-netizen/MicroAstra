// JNI bindings for the B20 measurement functions of the shared C++ engine. Thin: copies the
// Java pixel array, calls the C API and returns plain numbers. No logic lives here.
#include <jni.h>

#include <cstdint>
#include <vector>

#include "microastra.h"

namespace {

struct Context {
    ma_context *ctx = nullptr;
    Context() { ma_context_create(&ctx); }
    ~Context() { ma_context_destroy(ctx); }
};

jdoubleArray to_java(JNIEnv *env, const std::vector<jdouble> &values) {
    if (env->ExceptionCheck()) return nullptr;
    jdoubleArray array = env->NewDoubleArray(static_cast<jsize>(values.size()));
    if (array) env->SetDoubleArrayRegion(array, 0, static_cast<jsize>(values.size()), values.data());
    return array;
}

}  // namespace

// Returns {status, periodPx, periodUPx, umPerPx, umPerPxU, correlation, angleCorrectionDeg, residualRmsPx,
// graduations}. segment = {x0, y0, x1, y1}.
extern "C" JNIEXPORT jdoubleArray JNICALL
Java_com_microastra_foundation_MeasurementBridge_nativeCalibrateScale(JNIEnv *env, jobject, jbyteArray pixels,
                                                                      jint width, jint height,
                                                                      jdoubleArray segment, jint band,
                                                                      jdouble pitchUm, jdouble pitchUUm) {
    std::vector<jdouble> result(9, 0.0);
    result[0] = MA_INVALID_ARGUMENT;
    const int64_t expected = static_cast<int64_t>(width) * height;
    if (pixels && segment && width > 0 && height > 0 && band >= 0 &&
        env->GetArrayLength(pixels) == expected && env->GetArrayLength(segment) == 4) {
        std::vector<uint8_t> px(static_cast<size_t>(expected));
        env->GetByteArrayRegion(pixels, 0, static_cast<jsize>(expected),
                                reinterpret_cast<jbyte *>(px.data()));
        jdouble seg[4];
        env->GetDoubleArrayRegion(segment, 0, 4, seg);
        if (!env->ExceptionCheck()) {
            const ma_frame_v1 frame{sizeof(ma_frame_v1),
                                    MA_ABI_VERSION,
                                    static_cast<uint32_t>(width),
                                    static_cast<uint32_t>(height),
                                    MA_FORMAT_GRAY8,
                                    MA_COLOUR_LINEAR_GRAY,
                                    static_cast<size_t>(width),
                                    px.size(),
                                    px.data(),
                                    MA_TIMESTAMP_UNKNOWN,
                                    0};
            ma_scale_request_v1 request{};
            request.struct_size = sizeof request;
            request.abi_version = MA_ABI_VERSION;
            request.x0 = seg[0];
            request.y0 = seg[1];
            request.x1 = seg[2];
            request.y1 = seg[3];
            request.band_half_width = static_cast<uint32_t>(band);
            request.pitch_um = pitchUm;
            request.pitch_u_um = pitchUUm;
            ma_scale_calibration_v1 out{};
            out.struct_size = sizeof out;
            out.abi_version = MA_ABI_VERSION;
            Context context;
            result[0] = context.ctx ? ma_calibrate_scale_gray8(context.ctx, &frame, &request, &out)
                                    : MA_OUT_OF_MEMORY;
            result[1] = out.period_px;
            result[2] = out.period_u_px;
            result[3] = out.um_per_px;
            result[4] = out.um_per_px_u;
            result[5] = out.correlation;
            result[6] = out.angle_correction_deg;
            result[7] = out.residual_rms_px;
            result[8] = out.graduations;
        }
    }
    return to_java(env, result);
}

// Returns {status, lengthPx, lengthUm, lengthUUm}.
extern "C" JNIEXPORT jdoubleArray JNICALL
Java_com_microastra_foundation_MeasurementBridge_nativeMeasureLength(JNIEnv *env, jobject, jdouble umPerPx,
                                                                     jdouble umPerPxU, jdouble x0, jdouble y0,
                                                                     jdouble x1, jdouble y1,
                                                                     jdouble pointUPx) {
    ma_scale_calibration_v1 calibration{};
    calibration.struct_size = sizeof calibration;
    calibration.abi_version = MA_ABI_VERSION;
    calibration.um_per_px = umPerPx;
    calibration.um_per_px_u = umPerPxU;
    ma_length_v1 out{sizeof out, MA_ABI_VERSION, 0, 0, 0};
    const ma_status status = ma_measure_length(&calibration, x0, y0, x1, y1, pointUPx, &out);
    return to_java(env, {static_cast<jdouble>(status), out.length_px, out.length_um, out.length_u_um});
}

// Returns {status, lengthUm, lengthPx}.
extern "C" JNIEXPORT jdoubleArray JNICALL Java_com_microastra_foundation_MeasurementBridge_nativeScaleBar(
    JNIEnv *env, jobject, jdouble umPerPx, jint imageWidth, jdouble fraction) {
    ma_scale_bar_v1 out{sizeof out, MA_ABI_VERSION, 0, 0};
    const ma_status status = imageWidth > 0
                                 ? ma_scale_bar(umPerPx, static_cast<uint32_t>(imageWidth), fraction, &out)
                                 : MA_INVALID_ARGUMENT;
    return to_java(env, {static_cast<jdouble>(status), out.length_um, out.length_px});
}
