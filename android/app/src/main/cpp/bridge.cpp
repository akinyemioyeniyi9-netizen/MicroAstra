#include <jni.h>
#include "microastra.h"
extern "C" JNIEXPORT jint JNICALL Java_com_microastra_foundation_EngineBridge_abiVersion(JNIEnv*, jobject) {
    return static_cast<jint>(ma_abi_version());
}
extern "C" JNIEXPORT jlong JNICALL Java_com_microastra_foundation_EngineBridge_capabilityFlags(JNIEnv*, jobject) {
    uint64_t flags=0;
    return ma_query_capabilities(MA_ABI_VERSION,&flags)==MA_OK ? static_cast<jlong>(flags) : 0;
}
