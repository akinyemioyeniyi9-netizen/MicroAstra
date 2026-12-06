// JNI binding for B25 sky positions and pointing identification in the shared C++ engine. Thin: calls the C
// API and returns plain numbers. No logic lives here.
#include <jni.h>

#include <cstdint>
#include <vector>

#include "microastra.h"

namespace {

constexpr int kFields =
    10;  // kind, id, catalogue, ra, dec, azimuth, altitude, magnitude, distance, separation

ma_observer_v1 observer(jdouble lat, jdouble lon) {
    return {sizeof(ma_observer_v1), MA_ABI_VERSION, lat, lon};
}

std::vector<ma_sky_object_v1> blank(jint capacity) {
    std::vector<ma_sky_object_v1> v(static_cast<size_t>(capacity > 0 ? capacity : 0));
    for (auto &o : v) {
        o.struct_size = sizeof o;
        o.abi_version = MA_ABI_VERSION;
    }
    return v;
}

void append(std::vector<jdouble> &r, const ma_sky_object_v1 &o) {
    const jdouble values[kFields] = {static_cast<jdouble>(o.kind),
                                     static_cast<jdouble>(o.id),
                                     static_cast<jdouble>(o.catalogue),
                                     o.ra_deg,
                                     o.dec_deg,
                                     o.azimuth_deg,
                                     o.altitude_deg,
                                     o.magnitude,
                                     o.distance_au,
                                     o.separation_deg};
    r.insert(r.end(), values, values + kFields);
}

jdoubleArray toJava(JNIEnv *env, const std::vector<jdouble> &r) {
    if (env->ExceptionCheck()) return nullptr;
    jdoubleArray out = env->NewDoubleArray(static_cast<jsize>(r.size()));
    if (!out) return nullptr;
    env->SetDoubleArrayRegion(out, 0, static_cast<jsize>(r.size()), r.data());
    return out;
}

}  // namespace

// {status, then one object}.
extern "C" JNIEXPORT jdoubleArray JNICALL Java_com_microastra_foundation_SkyBridge_nativeBody(
    JNIEnv *env, jobject, jint body, jdouble unix_s, jdouble lat, jdouble lon) {
    const ma_observer_v1 obs = observer(lat, lon);
    auto o = blank(1);
    std::vector<jdouble> r{static_cast<jdouble>(ma_sky_body(body, unix_s, &obs, o.data()))};
    append(r, o[0]);
    return toJava(env, r);
}

// {status, total, written, then written objects}.
extern "C" JNIEXPORT jdoubleArray JNICALL Java_com_microastra_foundation_SkyBridge_nativeObjects(
    JNIEnv *env, jobject, jdouble unix_s, jdouble lat, jdouble lon, jdouble min_alt, jdouble max_mag,
    jint capacity) {
    const ma_observer_v1 obs = observer(lat, lon);
    auto o = blank(capacity);
    uint32_t total = 0;
    const ma_status status =
        capacity < 0 ? MA_INVALID_ARGUMENT
                     : ma_sky_objects(unix_s, &obs, min_alt, max_mag, o.empty() ? nullptr : o.data(),
                                      static_cast<uint32_t>(o.size()), &total);
    const uint32_t written =
        status == MA_OK ? (total < o.size() ? total : static_cast<uint32_t>(o.size())) : 0;
    std::vector<jdouble> r{static_cast<jdouble>(status), static_cast<jdouble>(total),
                           static_cast<jdouble>(written)};
    for (uint32_t i = 0; i < written; ++i)
        append(r, o[i]);
    return toJava(env, r);
}

// {status, total, written, identified, sunWarning, sunSeparation, then written candidates}.
extern "C" JNIEXPORT jdoubleArray JNICALL Java_com_microastra_foundation_SkyBridge_nativeIdentify(
    JNIEnv *env, jobject, jdouble unix_s, jdouble lat, jdouble lon, jdouble az, jdouble alt, jdouble radius,
    jint capacity) {
    const ma_observer_v1 obs = observer(lat, lon);
    auto o = blank(capacity);
    ma_sky_identification_v1 info{};
    info.struct_size = sizeof info;
    info.abi_version = MA_ABI_VERSION;
    const ma_status status =
        capacity < 0 ? MA_INVALID_ARGUMENT
                     : ma_sky_identify(unix_s, &obs, az, alt, radius, o.empty() ? nullptr : o.data(),
                                       static_cast<uint32_t>(o.size()), &info);
    std::vector<jdouble> r{static_cast<jdouble>(status),
                           static_cast<jdouble>(info.candidates_total),
                           static_cast<jdouble>(info.candidates_written),
                           static_cast<jdouble>(info.identified),
                           static_cast<jdouble>(info.sun_warning),
                           info.sun_separation_deg};
    for (uint32_t i = 0; i < info.candidates_written; ++i)
        append(r, o[i]);
    return toJava(env, r);
}

extern "C" JNIEXPORT jint JNICALL Java_com_microastra_foundation_SkyBridge_nativeCatalogueSize(JNIEnv *,
                                                                                               jobject) {
    return static_cast<jint>(ma_sky_catalogue_size());
}

// UTF-8 name of a catalogue star, or null.
extern "C" JNIEXPORT jstring JNICALL Java_com_microastra_foundation_SkyBridge_nativeStarName(JNIEnv *env,
                                                                                             jobject,
                                                                                             jint index) {
    char name[64];
    if (ma_sky_star_name(index, name, sizeof name) != MA_OK) return nullptr;
    return env->NewStringUTF(name);
}
