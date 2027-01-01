// JNI-прослойка над tinyasr и tinylid (Rust, C API). Класс kz.rlufe.hatshy.Light.
#include <jni.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include "tinyasr.h"
#include "tinylid.h"

static __thread char last_error[512];

static const char *utf(JNIEnv *env, jstring s) { return (*env)->GetStringUTFChars(env, s, NULL); }
static void release(JNIEnv *env, jstring s, const char *c) { (*env)->ReleaseStringUTFChars(env, s, c); }

JNIEXPORT jlong JNICALL Java_kz_rlufe_hatshy_Light_nativeLoad(JNIEnv *env, jobject self, jstring asr, jstring vad) {
    const char *a = utf(env, asr), *v = utf(env, vad);
    last_error[0] = 0;
    tinyasr_models *m = tinyasr_load_file(a, v, last_error, sizeof last_error);
    release(env, asr, a);
    release(env, vad, v);
    return (jlong)(intptr_t)m;
}

JNIEXPORT jstring JNICALL Java_kz_rlufe_hatshy_Light_nativeError(JNIEnv *env, jobject self) {
    return (*env)->NewStringUTF(env, last_error);
}

JNIEXPORT void JNICALL Java_kz_rlufe_hatshy_Light_nativeFree(JNIEnv *env, jobject self, jlong m) {
    tinyasr_free((tinyasr_models *)(intptr_t)m);
}

JNIEXPORT void JNICALL Java_kz_rlufe_hatshy_Light_nativeSetThreads(JNIEnv *env, jobject self, jlong m, jint n) {
    tinyasr_set_threads((tinyasr_models *)(intptr_t)m, (uint32_t)n);
}

// Весь кусок одним файлом. Возвращает JSON-массив слов {"text","start","end"}.
JNIEXPORT jstring JNICALL Java_kz_rlufe_hatshy_Light_nativeTranscribe(JNIEnv *env, jobject self, jlong m, jstring lang, jfloatArray pcm) {
    const char *l = utf(env, lang);
    last_error[0] = 0;
    tinyasr_file *f = tinyasr_file_new((tinyasr_models *)(intptr_t)m, l, 0, last_error, sizeof last_error);
    release(env, lang, l);
    if (f == NULL) return NULL;
    jsize n = (*env)->GetArrayLength(env, pcm);
    jfloat *samples = (*env)->GetFloatArrayElements(env, pcm, NULL);
    tinyasr_file_push(f, samples, (size_t)n);
    (*env)->ReleaseFloatArrayElements(env, pcm, samples, JNI_ABORT);
    tinyasr_file_finish(f);
    size_t cap = 4096, len = 0;
    char *out = malloc(cap);
    out[len++] = '[';
    int first = 1;
    for (;;) {
        const char *piece = tinyasr_file_next(f);
        if (piece == NULL) break;
        size_t pl = strlen(piece);
        if (pl < 2 || piece[0] != '[') continue;
        const char *body = piece + 1;
        size_t bl = pl - 2; // без скобок
        if (bl == 0) continue;
        if (len + bl + 2 > cap) { while (len + bl + 2 > cap) cap *= 2; out = realloc(out, cap); }
        if (!first) out[len++] = ',';
        memcpy(out + len, body, bl);
        len += bl;
        first = 0;
    }
    out[len++] = ']';
    out[len] = 0;
    tinyasr_file_free(f);
    jstring result = (*env)->NewStringUTF(env, out);
    free(out);
    return result;
}

JNIEXPORT jlong JNICALL Java_kz_rlufe_hatshy_Light_nativeLoadDetector(JNIEnv *env, jobject self, jstring path) {
    const char *p = utf(env, path);
    FILE *fp = fopen(p, "rb");
    release(env, path, p);
    if (fp == NULL) return 0;
    fseek(fp, 0, SEEK_END);
    long size = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    uint8_t *data = malloc((size_t)size);
    size_t got = fread(data, 1, (size_t)size, fp);
    fclose(fp);
    TinylidModel *m = got == (size_t)size ? tinylid_load(data, (size_t)size) : NULL;
    free(data);
    return (jlong)(intptr_t)m;
}

JNIEXPORT void JNICALL Java_kz_rlufe_hatshy_Light_nativeFreeDetector(JNIEnv *env, jobject self, jlong m) {
    tinylid_free((TinylidModel *)(intptr_t)m);
}

JNIEXPORT void JNICALL Java_kz_rlufe_hatshy_Light_nativeDetectorThreads(JNIEnv *env, jobject self, jlong m, jint n) {
    tinylid_set_threads((TinylidModel *)(intptr_t)m, (uint32_t)n);
}

JNIEXPORT jobjectArray JNICALL Java_kz_rlufe_hatshy_Light_nativeDetectorLanguages(JNIEnv *env, jobject self, jlong m) {
    TinylidModel *d = (TinylidModel *)(intptr_t)m;
    uint32_t count = tinylid_num_languages(d);
    jclass string = (*env)->FindClass(env, "java/lang/String");
    jobjectArray array = (*env)->NewObjectArray(env, (jsize)count, string, NULL);
    for (uint32_t i = 0; i < count; i++) {
        const char *name = tinylid_language(d, i);
        jstring s = (*env)->NewStringUTF(env, name ? name : "");
        (*env)->SetObjectArrayElement(env, array, (jsize)i, s);
        (*env)->DeleteLocalRef(env, s);
    }
    return array;
}

JNIEXPORT jfloatArray JNICALL Java_kz_rlufe_hatshy_Light_nativeDetect(JNIEnv *env, jobject self, jlong m, jfloatArray pcm, jint rate) {
    TinylidModel *d = (TinylidModel *)(intptr_t)m;
    uint32_t count = tinylid_num_languages(d);
    float *probs = calloc(count, sizeof(float));
    jsize n = (*env)->GetArrayLength(env, pcm);
    jfloat *samples = (*env)->GetFloatArrayElements(env, pcm, NULL);
    int32_t status = tinylid_predict_parallel(d, samples, (size_t)n, (uint32_t)rate, 0, probs);
    (*env)->ReleaseFloatArrayElements(env, pcm, samples, JNI_ABORT);
    jfloatArray result = NULL;
    if (status == 0) {
        result = (*env)->NewFloatArray(env, (jsize)count);
        (*env)->SetFloatArrayRegion(env, result, 0, (jsize)count, probs);
    }
    free(probs);
    return result;
}
