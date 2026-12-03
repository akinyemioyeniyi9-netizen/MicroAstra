// JNI binding for B21 focus stacking in the shared C++ engine. Thin: copies the Java frames,
// calls the C API and returns plain numbers. No logic lives here.
#include <jni.h>

#include <cstdint>
#include <vector>

#include "microastra.h"

// Writes the stacked image into `output` and the per-pixel frame choice into `index`; returns
// {status, width, height, referenceFrame, unalignedMask, undeterminedPixels, dx0, dy0, dx1, dy1, ...}.
extern "C" JNIEXPORT jlongArray JNICALL Java_com_microastra_foundation_FocusStackBridge_nativeFocusStack(
    JNIEnv *env, jobject, jobjectArray frames, jint width, jint height, jbyteArray output, jbyteArray index) {
    const jsize count = frames ? env->GetArrayLength(frames) : 0;
    std::vector<jlong> result(6 + 2 * MA_FOCUS_MAX_FRAMES, 0);
    result[0] = MA_INVALID_ARGUMENT;
    const int64_t size = static_cast<int64_t>(width) * height;
    bool ok = output && index && width > 0 && height > 0 && count >= 2 &&
              count <= static_cast<jsize>(MA_FOCUS_MAX_FRAMES) &&
              env->GetArrayLength(output) == env->GetArrayLength(index);
    std::vector<std::vector<uint8_t>> pixels;
    for (jsize i = 0; ok && i < count; ++i) {
        auto *array = static_cast<jbyteArray>(env->GetObjectArrayElement(frames, i));
        ok = array && env->GetArrayLength(array) == size;
        if (ok) {
            pixels.emplace_back(static_cast<size_t>(size));
            env->GetByteArrayRegion(array, 0, static_cast<jsize>(size),
                                    reinterpret_cast<jbyte *>(pixels.back().data()));
            ok = !env->ExceptionCheck();
        }
        if (array) env->DeleteLocalRef(array);
    }
    if (ok) {
        std::vector<ma_frame_v1> views;
        std::vector<const ma_frame_v1 *> pointers;
        views.reserve(pixels.size());
        for (const auto &p : pixels)
            views.push_back(ma_frame_v1{sizeof(ma_frame_v1), MA_ABI_VERSION, static_cast<uint32_t>(width),
                                        static_cast<uint32_t>(height), MA_FORMAT_GRAY8, MA_COLOUR_LINEAR_GRAY,
                                        static_cast<size_t>(width), p.size(), p.data(), MA_TIMESTAMP_UNKNOWN,
                                        0});
        for (const auto &v : views)
            pointers.push_back(&v);
        const auto capacity = static_cast<size_t>(env->GetArrayLength(output));
        std::vector<uint8_t> stacked(capacity), choice(capacity);
        ma_focus_stack_v1 info{};
        info.struct_size = sizeof info;
        info.abi_version = MA_ABI_VERSION;
        ma_context *ctx = nullptr;
        if (ma_context_create(&ctx) == MA_OK) {
            result[0] = ma_focus_stack_gray8(ctx, pointers.data(), static_cast<uint32_t>(count),
                                             stacked.data(), choice.data(), capacity, &info);
            ma_context_destroy(ctx);
        } else {
            result[0] = MA_OUT_OF_MEMORY;
        }
        result[1] = info.width;
        result[2] = info.height;
        result[3] = info.reference_frame;
        result[4] = info.unaligned_mask;
        result[5] = static_cast<jlong>(info.undetermined_pixels);
        for (uint32_t i = 0; i < MA_FOCUS_MAX_FRAMES; ++i) {
            result[6 + 2 * i] = info.dx[i];
            result[7 + 2 * i] = info.dy[i];
        }
        if (result[0] == MA_OK) {
            env->SetByteArrayRegion(output, 0, static_cast<jsize>(capacity),
                                    reinterpret_cast<const jbyte *>(stacked.data()));
            env->SetByteArrayRegion(index, 0, static_cast<jsize>(capacity),
                                    reinterpret_cast<const jbyte *>(choice.data()));
        }
    }
    if (env->ExceptionCheck()) return nullptr;
    jlongArray array = env->NewLongArray(static_cast<jsize>(result.size()));
    if (array) env->SetLongArrayRegion(array, 0, static_cast<jsize>(result.size()), result.data());
    return array;
}
