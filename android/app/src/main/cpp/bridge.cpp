// JNI bindings for the shared C++ engine. Thin: copies Java arrays into native buffers,
// calls the C API, and returns plain status codes. No logic lives here.
#include <jni.h>

#include <cstdint>
#include <vector>

#include "microastra.h"

namespace {

bool copy_frame(JNIEnv *env, jbyteArray array, jint width, jint height, std::vector<uint8_t> &out) {
    if (!array || width <= 0 || height <= 0) return false;
    const auto expected = static_cast<int64_t>(width) * height;
    if (env->GetArrayLength(array) != expected) return false;
    out.resize(static_cast<size_t>(expected));
    env->GetByteArrayRegion(array, 0, static_cast<jsize>(expected), reinterpret_cast<jbyte *>(out.data()));
    return !env->ExceptionCheck();
}

ma_frame_v1 frame(const std::vector<uint8_t> &px, jint width, jint height) {
    return ma_frame_v1{sizeof(ma_frame_v1),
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
}

struct Context {
    ma_context *ctx = nullptr;
    Context() { ma_context_create(&ctx); }
    ~Context() { ma_context_destroy(ctx); }
};

}  // namespace

extern "C" JNIEXPORT jint JNICALL Java_com_microastra_foundation_EngineBridge_abiVersion(JNIEnv *, jobject) {
    return static_cast<jint>(ma_abi_version());
}

extern "C" JNIEXPORT jlong JNICALL Java_com_microastra_foundation_EngineBridge_capabilityFlags(JNIEnv *,
                                                                                               jobject) {
    uint64_t flags = 0;
    return ma_query_capabilities(MA_ABI_VERSION, &flags) == MA_OK ? static_cast<jlong>(flags) : 0;
}

// Returns {status, dx, dy}.
extern "C" JNIEXPORT jintArray JNICALL Java_com_microastra_foundation_EngineBridge_nativeRegister(
    JNIEnv *env, jobject, jbyteArray reference, jbyteArray moving, jint width, jint height, jint radius) {
    jint result[3] = {MA_INVALID_ARGUMENT, 0, 0};
    std::vector<uint8_t> a, b;
    if (radius > 0 && copy_frame(env, reference, width, height, a) &&
        copy_frame(env, moving, width, height, b)) {
        Context context;
        if (!context.ctx) {
            result[0] = MA_OUT_OF_MEMORY;
        } else {
            const ma_frame_v1 fa = frame(a, width, height), fb = frame(b, width, height);
            ma_registration_v1 out{sizeof out, MA_ABI_VERSION, 0, 0, 0, 0, 0};
            result[0] = static_cast<jint>(
                ma_register_translation_gray8(context.ctx, &fa, &fb, static_cast<uint32_t>(radius), &out));
            result[1] = out.dx;
            result[2] = out.dy;
        }
    }
    if (env->ExceptionCheck()) return nullptr;
    jintArray array = env->NewIntArray(3);
    if (array) env->SetIntArrayRegion(array, 0, 3, result);
    return array;
}

// Writes the stacked image into `output`; returns {status, width, height, failedFrame, dx0, dy0, dx1, dy1,
// ...}.
extern "C" JNIEXPORT jintArray JNICALL Java_com_microastra_foundation_EngineBridge_nativeAlignedStack(
    JNIEnv *env, jobject, jobjectArray frames, jint width, jint height, jint radius, jbyteArray output) {
    const jsize count = frames ? env->GetArrayLength(frames) : 0;
    std::vector<jint> result(4 + 2 * MA_STACK_MAX_FRAMES, 0);
    result[0] = MA_INVALID_ARGUMENT;
    std::vector<std::vector<uint8_t>> pixels;
    bool ok = output && radius > 0 && count >= 2 && count <= static_cast<jsize>(MA_STACK_MAX_FRAMES);
    for (jsize i = 0; ok && i < count; ++i) {
        auto *array = static_cast<jbyteArray>(env->GetObjectArrayElement(frames, i));
        pixels.emplace_back();
        ok = copy_frame(env, array, width, height, pixels.back());
        if (array) env->DeleteLocalRef(array);
    }
    if (ok) {
        Context context;
        std::vector<ma_frame_v1> views;
        std::vector<const ma_frame_v1 *> pointers;
        views.reserve(pixels.size());
        for (const auto &p : pixels)
            views.push_back(frame(p, width, height));
        for (const auto &v : views)
            pointers.push_back(&v);
        std::vector<uint8_t> stacked(static_cast<size_t>(env->GetArrayLength(output)));
        ma_stack_v1 info{};
        info.struct_size = sizeof info;
        info.abi_version = MA_ABI_VERSION;
        result[0] = context.ctx ? static_cast<jint>(ma_aligned_stack_gray8(
                                      context.ctx, pointers.data(), static_cast<uint32_t>(count),
                                      static_cast<uint32_t>(radius), stacked.data(), stacked.size(), &info))
                                : MA_OUT_OF_MEMORY;
        result[1] = static_cast<jint>(info.width);
        result[2] = static_cast<jint>(info.height);
        result[3] = static_cast<jint>(info.failed_frame);
        for (uint32_t i = 0; i < MA_STACK_MAX_FRAMES; ++i) {
            result[4 + 2 * i] = info.dx[i];
            result[5 + 2 * i] = info.dy[i];
        }
        if (result[0] == MA_OK)
            env->SetByteArrayRegion(output, 0, static_cast<jsize>(stacked.size()),
                                    reinterpret_cast<const jbyte *>(stacked.data()));
    }
    if (env->ExceptionCheck()) return nullptr;
    jintArray array = env->NewIntArray(static_cast<jsize>(result.size()));
    if (array) env->SetIntArrayRegion(array, 0, static_cast<jsize>(result.size()), result.data());
    return array;
}

// Two-level burst stack. Writes the stacked image into `output`; returns {status, width, height, failedFrame,
// coarseAmbiguousMask, dx0, dy0, dx1, dy1, ...}.
extern "C" JNIEXPORT jintArray JNICALL Java_com_microastra_foundation_EngineBridge_nativeBurstStack(
    JNIEnv *env, jobject, jobjectArray frames, jint width, jint height, jbyteArray output) {
    const jsize count = frames ? env->GetArrayLength(frames) : 0;
    std::vector<jint> result(5 + 2 * MA_STACK_MAX_FRAMES, 0);
    result[0] = MA_INVALID_ARGUMENT;
    std::vector<std::vector<uint8_t>> pixels;
    bool ok = output && count >= 2 && count <= static_cast<jsize>(MA_STACK_MAX_FRAMES);
    for (jsize i = 0; ok && i < count; ++i) {
        auto *array = static_cast<jbyteArray>(env->GetObjectArrayElement(frames, i));
        pixels.emplace_back();
        ok = copy_frame(env, array, width, height, pixels.back());
        if (array) env->DeleteLocalRef(array);
    }
    if (ok) {
        Context context;
        std::vector<ma_frame_v1> views;
        std::vector<const ma_frame_v1 *> pointers;
        views.reserve(pixels.size());
        for (const auto &p : pixels)
            views.push_back(frame(p, width, height));
        for (const auto &v : views)
            pointers.push_back(&v);
        std::vector<uint8_t> stacked(static_cast<size_t>(env->GetArrayLength(output)));
        ma_burst_v1 info{};
        info.struct_size = sizeof info;
        info.abi_version = MA_ABI_VERSION;
        result[0] = context.ctx ? static_cast<jint>(ma_burst_stack_gray8(
                                      context.ctx, pointers.data(), static_cast<uint32_t>(count),
                                      stacked.data(), stacked.size(), &info))
                                : MA_OUT_OF_MEMORY;
        result[1] = static_cast<jint>(info.width);
        result[2] = static_cast<jint>(info.height);
        result[3] = static_cast<jint>(info.failed_frame);
        result[4] = static_cast<jint>(info.coarse_ambiguous_mask);
        for (uint32_t i = 0; i < MA_STACK_MAX_FRAMES; ++i) {
            result[5 + 2 * i] = info.dx[i];
            result[6 + 2 * i] = info.dy[i];
        }
        if (result[0] == MA_OK)
            env->SetByteArrayRegion(output, 0, static_cast<jsize>(stacked.size()),
                                    reinterpret_cast<const jbyte *>(stacked.data()));
    }
    if (env->ExceptionCheck()) return nullptr;
    jintArray array = env->NewIntArray(static_cast<jsize>(result.size()));
    if (array) env->SetIntArrayRegion(array, 0, static_cast<jsize>(result.size()), result.data());
    return array;
}
