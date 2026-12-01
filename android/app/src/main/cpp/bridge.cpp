#include <jni.h>
#include "microastra.h"
extern "C" JNIEXPORT jint JNICALL Java_com_microastra_foundation_EngineBridge_abiVersion(JNIEnv*, jobject) {
    return static_cast<jint>(ma_abi_version());
}
