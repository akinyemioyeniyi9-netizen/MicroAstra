// JNI binding for B22 object counting in the shared C++ engine. Thin: copies the Java pixels,
// calls the C API and returns plain numbers. No logic lives here.
#include <jni.h>

#include <cstdint>
#include <vector>

#include "microastra.h"

// Returns {status, polarity, threshold, separability, counted, clumps, countLow, countHigh, unresolved, edge,
// medianAreaPx, objectsTotal, n, then n x (cx, cy, areaPx, flags)}.
extern "C" JNIEXPORT jdoubleArray JNICALL Java_com_microastra_foundation_CountingBridge_nativeCount(
    JNIEnv *env, jobject, jbyteArray pixels, jint width, jint height, jint polarity, jint minArea,
    jint capacity) {
    std::vector<jdouble> result(13, 0.0);
    result[0] = MA_INVALID_ARGUMENT;
    const int64_t size = static_cast<int64_t>(width) * height;
    if (pixels && width > 0 && height > 0 && polarity >= 0 && minArea > 0 && capacity >= 0 &&
        capacity <= 65536 && env->GetArrayLength(pixels) == size) {
        std::vector<uint8_t> px(static_cast<size_t>(size));
        env->GetByteArrayRegion(pixels, 0, static_cast<jsize>(size), reinterpret_cast<jbyte *>(px.data()));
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
            std::vector<ma_object_v1> objects(static_cast<size_t>(capacity));
            ma_count_v1 info{};
            info.struct_size = sizeof info;
            info.abi_version = MA_ABI_VERSION;
            ma_context *ctx = nullptr;
            if (ma_context_create(&ctx) == MA_OK) {
                result[0] = ma_count_objects_gray8(
                    ctx, &frame, static_cast<uint32_t>(polarity), static_cast<uint32_t>(minArea),
                    capacity ? objects.data() : nullptr, static_cast<uint32_t>(capacity), &info);
                ma_context_destroy(ctx);
            } else {
                result[0] = MA_OUT_OF_MEMORY;
            }
            result[1] = info.polarity;
            result[2] = info.threshold;
            result[3] = info.separability;
            result[4] = info.counted;
            result[5] = info.clumps;
            result[6] = info.count_low;
            result[7] = info.count_high;
            result[8] = info.unresolved;
            result[9] = info.edge;
            result[10] = info.median_area_px;
            result[11] = info.objects_total;
            result[12] = info.objects_written;
            for (uint32_t i = 0; i < info.objects_written; ++i) {
                result.push_back(objects[i].cx);
                result.push_back(objects[i].cy);
                result.push_back(objects[i].area_px);
                result.push_back(objects[i].flags);
            }
        }
    }
    if (env->ExceptionCheck()) return nullptr;
    jdoubleArray array = env->NewDoubleArray(static_cast<jsize>(result.size()));
    if (array) env->SetDoubleArrayRegion(array, 0, static_cast<jsize>(result.size()), result.data());
    return array;
}
