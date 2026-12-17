// JNI holds the original byte arrays only for the call. Kotlin encodes standard
// UTF-8, including U+0000 and supplementary characters, exactly like Swift.
#include "velvet.h"
#include <jni.h>
#define METHOD(name) Java_tv_velvet_core_VelvetCore_##name
#define RECEIVER JNIEnv *env, jobject self

JNIEXPORT jint JNICALL METHOD(rank)(RECEIVER, jbyteArray title, jbyteArray quality,
                                     jbyteArray preferred, jint ready) {
    jint result = 0;
    jbyte *t = (*env)->GetByteArrayElements(env, title, NULL);
    if (!t) return result;
    jbyte *q = (*env)->GetByteArrayElements(env, quality, NULL);
    if (q) {
        jbyte *p = (*env)->GetByteArrayElements(env, preferred, NULL);
        if (p) {
            result = velvet_rank((const char *)t, (*env)->GetArrayLength(env, title),
                                 (const char *)q, (*env)->GetArrayLength(env, quality),
                                 (const char *)p, (*env)->GetArrayLength(env, preferred), ready);
            (*env)->ReleaseByteArrayElements(env, preferred, p, JNI_ABORT);
        }
        (*env)->ReleaseByteArrayElements(env, quality, q, JNI_ABORT);
    }
    (*env)->ReleaseByteArrayElements(env, title, t, JNI_ABORT);
    return result;
}

JNIEXPORT jboolean JNICALL METHOD(validPath)(RECEIVER, jbyteArray path) {
    jbyte *data = (*env)->GetByteArrayElements(env, path, NULL);
    if (!data) return false;
    bool valid = velvet_handoff((const char *)data, (*env)->GetArrayLength(env, path));
    (*env)->ReleaseByteArrayElements(env, path, data, JNI_ABORT);
    return valid;
}

JNIEXPORT jboolean JNICALL METHOD(completed)(RECEIVER, jlong position, jlong duration) {
    return velvet_completed(position, duration);
}

JNIEXPORT jlong JNICALL METHOD(startupWaitMs)(RECEIVER, jlong elapsed, jlong sinceReady,
                                                jint pending, jboolean ready) {
    return velvet_startup_wait_ms(elapsed, sinceReady, pending, ready);
}

JNIEXPORT jboolean JNICALL METHOD(failover)(RECEIVER, jlong now, jlong start, jlong progress,
                                            jlong retry, jboolean established, jboolean fast_startup) {
    return velvet_failover(now, start, progress, retry, established, fast_startup);
}

JNIEXPORT jboolean JNICALL METHOD(rebuffer)(RECEIVER, jboolean buffering, jboolean eligible,
                                            jboolean played, jboolean seeking) {
    return velvet_rebuffer(buffering, eligible, played, seeking);
}

JNIEXPORT jboolean JNICALL METHOD(display)(RECEIVER, jboolean dv, jboolean pq, jboolean hlg,
                                        jboolean screenDv, jboolean screenPq, jboolean screenHlg) {
    return velvet_display(dv, pq, hlg, screenDv, screenPq, screenHlg);
}

JNIEXPORT jboolean JNICALL METHOD(localOrigin)(RECEIVER, jbyteArray host) {
    jbyte *data = (*env)->GetByteArrayElements(env, host, NULL);
    if (!data) return false;
    bool local = velvet_local_origin((const char *)data, (*env)->GetArrayLength(env, host));
    (*env)->ReleaseByteArrayElements(env, host, data, JNI_ABORT);
    return local;
}

JNIEXPORT jboolean JNICALL METHOD(acceptUpdate)(RECEIVER, jlong incoming, jlong local) {
    return velvet_accept_update(incoming, local);
}

JNIEXPORT jboolean JNICALL METHOD(allowSwitch)(RECEIVER, jboolean established, jint attempts,
                                               jint maximum, jboolean hasCandidate) {
    return velvet_allow_switch(established, attempts, maximum, hasCandidate);
}

JNIEXPORT jboolean JNICALL METHOD(handoffPosition)(RECEIVER, jlong position, jlong target,
                                                  jboolean playing, jboolean seeking) {
    return velvet_handoff_position(position, target, playing, seeking);
}
