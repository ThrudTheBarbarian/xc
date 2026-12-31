// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.
//
// Under Section 7 of GPL version 3, you are granted additional permissions
// described in the GCC Runtime Library Exception, version 3.1, as published
// by the Free Software Foundation -- see COPYING.RUNTIME in this directory's
// parent.
//
// The effect of that exception is the point: a program compiled by xcc
// contains parts of this file, and the exception is what leaves that program
// under whatever licence its author chooses, including a proprietary one.
//
// This file is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.

// android-glue.c — the NativeActivity entry point for `-A android --emit-apk`.
//
// This is the WHOLE glue. The NDK ships android_native_app_glue.c for this job,
// and we deliberately do not use it: it is 1600 lines of event-loop and
// lifecycle plumbing for an app that draws, and an xtc program packaged this way
// runs `main` and finishes. Everything it would give us goes unused, and
// vendoring it would mean carrying AOSP-derived code — and, once the toolchain
// stopped needing clang, AOSP-derived generated ASSEMBLY — for no gain.
//
// Leaving `activity->callbacks` zeroed is safe: the framework null-checks every
// one before calling it (frameworks/base's android_view_NativeActivity.cpp).
//
// Two things this must get right. It has to RETURN promptly — onCreate runs on
// the UI thread, and running the program there would hang the activity — hence
// the detached thread. And the program's output has to become visible: stdout
// and stderr are dup'd onto a pipe that a second thread drains into logcat, so
// the runtime's printf works UNCHANGED and knows nothing about Android.
//
// ONE source for both link paths: the clang path compiles this file, and the
// in-house path assembles glue-android.s, which is generated FROM it by
// gen-glue-android.sh. A second, hand-kept copy of it would drift.
#include <android/native_activity.h>
#include <android/log.h>
#include <jni.h>
#include <unistd.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

extern int xt_main(void);

// ── IPC's side of the glue ──────────────────────────────────────────────────
//
// The service process runs the same program its <service> class loads (JNI
// native methods below); the client process binds to it through XcIPC. The
// JNI work stays in C here, and the transport in the runtime library reaches
// it through these helpers and the three hooks the library installs when a
// program imports IPC, so an APK that does not use IPC carries no binder
// symbols at all.
static JavaVM* gVm;
static jobject gCtx;             // the NativeActivity (client) or app Context (service)

void* (* volatile xt_android_hook_bind)(void* env, const char* name);
void (* volatile xt_android_hook_connected)(void* env, int id, void* binder);
void (* volatile xt_android_hook_disconnected)(int id);

static JNIEnv* xt_env(int* attached)
    {
    JNIEnv* env = 0;
    *attached = 0;
    if (!gVm)
        return 0;
    if ((*gVm)->GetEnv(gVm, (void**)&env, JNI_VERSION_1_6) != JNI_OK)
        {
        if ((*gVm)->AttachCurrentThread(gVm, &env, 0) != JNI_OK)
            return 0;
        *attached = 1;
        }
    return env;
    }

static void xt_detach(JNIEnv* env, int attached)
    {
    if (attached && gVm)
        (*gVm)->DetachCurrentThread(gVm);
    }

// org.compile_xc.XcIPC, through the Context's class loader (FindClass from a
// native frame sees only the system loader). A local reference; delete it.
static jclass xt_helper(JNIEnv* env)
    {
    if (!gCtx)
        return 0;
    jclass c0 = (*env)->GetObjectClass(env, gCtx);
    if (!c0)
        return 0;
    jmethodID getCl = (*env)->GetMethodID(env, c0, "getClassLoader", "()Ljava/lang/ClassLoader;");
    jobject loader = getCl ? (*env)->CallObjectMethod(env, gCtx, getCl) : 0;
    jclass c1 = loader ? (*env)->GetObjectClass(env, loader) : 0;
    jmethodID load = c1 ? (*env)->GetMethodID(env, c1, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;") : 0;
    jstring nm = load ? (*env)->NewStringUTF(env, "org.compile_xc.XcIPC") : 0;
    jclass out = (load && nm) ? (jclass)(*env)->CallObjectMethod(env, loader, load, nm) : 0;
    if ((*env)->ExceptionCheck(env))
        {
        (*env)->ExceptionClear(env);
        out = 0;
        }
    if (nm) (*env)->DeleteLocalRef(env, nm);
    if (c1) (*env)->DeleteLocalRef(env, c1);
    if (loader) (*env)->DeleteLocalRef(env, loader);
    if (c0) (*env)->DeleteLocalRef(env, c0);
    return out;
    }

void* xt_android_make_connection(int id)
    {
    int att;
    JNIEnv* env = xt_env(&att);
    if (!env)
        return 0;
    jclass c = xt_helper(env);
    jmethodID m = c ? (*env)->GetStaticMethodID(env, c, "makeConnection", "(I)Landroid/content/ServiceConnection;") : 0;
    jobject o = m ? (*env)->CallStaticObjectMethod(env, c, m, (jint)id) : 0;
    if ((*env)->ExceptionCheck(env))
        {
        (*env)->ExceptionClear(env);
        o = 0;
        }
    jobject g = o ? (*env)->NewGlobalRef(env, o) : 0;
    if (o) (*env)->DeleteLocalRef(env, o);
    if (c) (*env)->DeleteLocalRef(env, c);
    xt_detach(env, att);
    return (void*)g;
    }

void xt_android_drop(void* ref)
    {
    int att;
    JNIEnv* env = xt_env(&att);
    if (env && ref)
        (*env)->DeleteGlobalRef(env, (jobject)ref);
    xt_detach(env, att);
    }

int xt_android_bind(void* conn, const char* pkg)
    {
    int att;
    JNIEnv* env = xt_env(&att);
    if (!env || !gCtx || !conn || !pkg)
        {
        xt_detach(env, att);
        return 0;
        }
    jclass c = xt_helper(env);
    jmethodID m = c ? (*env)->GetStaticMethodID(env, c, "bind",
        "(Landroid/content/Context;Landroid/content/ServiceConnection;Ljava/lang/String;)I") : 0;
    jstring p = m ? (*env)->NewStringUTF(env, pkg) : 0;
    jint r = (m && p) ? (*env)->CallStaticIntMethod(env, c, m, gCtx, (jobject)conn, p) : 0;
    if ((*env)->ExceptionCheck(env))
        {
        (*env)->ExceptionClear(env);
        r = 0;
        }
    if (p) (*env)->DeleteLocalRef(env, p);
    if (c) (*env)->DeleteLocalRef(env, c);
    xt_detach(env, att);
    return (int)r;
    }

void xt_android_unbind(void* conn)
    {
    int att;
    JNIEnv* env = xt_env(&att);
    if (env && gCtx && conn)
        {
        jclass c = xt_helper(env);
        jmethodID m = c ? (*env)->GetStaticMethodID(env, c, "unbind",
            "(Landroid/content/Context;Landroid/content/ServiceConnection;)V") : 0;
        if (m)
            (*env)->CallStaticVoidMethod(env, c, m, gCtx, (jobject)conn);
        if ((*env)->ExceptionCheck(env))
            (*env)->ExceptionClear(env);
        if (c) (*env)->DeleteLocalRef(env, c);
        }
    xt_detach(env, att);
    }

int xt_android_my_uid(void)
    {
    int att;
    JNIEnv* env = xt_env(&att);
    if (!env)
        return -1;
    jclass c = xt_helper(env);
    jmethodID m = c ? (*env)->GetStaticMethodID(env, c, "myUid", "()I") : 0;
    jint r = m ? (*env)->CallStaticIntMethod(env, c, m) : -1;
    if ((*env)->ExceptionCheck(env))
        {
        (*env)->ExceptionClear(env);
        r = -1;
        }
    if (c) (*env)->DeleteLocalRef(env, c);
    xt_detach(env, att);
    return (int)r;
    }

int xt_android_uid_for_package(const char* pkg)
    {
    int att;
    JNIEnv* env = xt_env(&att);
    if (!env || !gCtx || !pkg)
        {
        xt_detach(env, att);
        return -1;
        }
    jclass c = xt_helper(env);
    jmethodID m = c ? (*env)->GetStaticMethodID(env, c, "uidForPackage",
        "(Landroid/content/Context;Ljava/lang/String;)I") : 0;
    jstring p = m ? (*env)->NewStringUTF(env, pkg) : 0;
    jint r = (m && p) ? (*env)->CallStaticIntMethod(env, c, m, gCtx, p) : -1;
    if ((*env)->ExceptionCheck(env))
        {
        (*env)->ExceptionClear(env);
        r = -1;
        }
    if (p) (*env)->DeleteLocalRef(env, p);
    if (c) (*env)->DeleteLocalRef(env, c);
    xt_detach(env, att);
    return (int)r;
    }

int xt_android_same_signature(int uid1, int uid2)
    {
    int att;
    JNIEnv* env = xt_env(&att);
    if (!env || !gCtx)
        {
        xt_detach(env, att);
        return 0;
        }
    jclass c = xt_helper(env);
    jmethodID m = c ? (*env)->GetStaticMethodID(env, c, "sameSignature",
        "(Landroid/content/Context;II)Z") : 0;
    jboolean r = m ? (*env)->CallStaticBooleanMethod(env, c, m, gCtx, (jint)uid1, (jint)uid2) : JNI_FALSE;
    if ((*env)->ExceptionCheck(env))
        {
        (*env)->ExceptionClear(env);
        r = JNI_FALSE;
        }
    if (c) (*env)->DeleteLocalRef(env, c);
    xt_detach(env, att);
    return r == JNI_TRUE ? 1 : 0;
    }

// Copy bytes of a Java byte[] returned by `meth` (signature ()[B or (I)[B or
// (String)[B) into out; its length, or -1.
static int xt_cert_copy(JNIEnv* env, jbyteArray a, unsigned char* out, int max)
    {
    if (!a)
        return -1;
    jsize n = (*env)->GetArrayLength(env, a);
    if (n <= 0 || n > max)
        {
        (*env)->DeleteLocalRef(env, a);
        return -1;
        }
    (*env)->GetByteArrayRegion(env, a, 0, n, (jbyte*)out);
    (*env)->DeleteLocalRef(env, a);
    return (int)n;
    }

int xt_android_cert_uid(int uid, unsigned char* out, int max)
    {
    int att;
    JNIEnv* env = xt_env(&att);
    if (!env || !gCtx || !out || max <= 0)
        {
        xt_detach(env, att);
        return -1;
        }
    jclass c = xt_helper(env);
    jmethodID m = c ? (*env)->GetStaticMethodID(env, c, "certForUid", "(Landroid/content/Context;I)[B") : 0;
    jbyteArray a = m ? (jbyteArray)(*env)->CallStaticObjectMethod(env, c, m, gCtx, (jint)uid) : 0;
    if ((*env)->ExceptionCheck(env))
        {
        (*env)->ExceptionClear(env);
        a = 0;
        }
    int r = xt_cert_copy(env, a, out, max);
    if (c) (*env)->DeleteLocalRef(env, c);
    xt_detach(env, att);
    return r;
    }

int xt_android_cert_package(const char* pkg, unsigned char* out, int max)
    {
    int att;
    JNIEnv* env = xt_env(&att);
    if (!env || !gCtx || !pkg || !out || max <= 0)
        {
        xt_detach(env, att);
        return -1;
        }
    jclass c = xt_helper(env);
    jmethodID m = c ? (*env)->GetStaticMethodID(env, c, "certForPackage",
        "(Landroid/content/Context;Ljava/lang/String;)[B") : 0;
    jstring p = m ? (*env)->NewStringUTF(env, pkg) : 0;
    jbyteArray a = (m && p) ? (jbyteArray)(*env)->CallStaticObjectMethod(env, c, m, gCtx, p) : 0;
    if ((*env)->ExceptionCheck(env))
        {
        (*env)->ExceptionClear(env);
        a = 0;
        }
    if (p) (*env)->DeleteLocalRef(env, p);
    int r = xt_cert_copy(env, a, out, max);
    if (c) (*env)->DeleteLocalRef(env, c);
    xt_detach(env, att);
    return r;
    }

static void* xt_service_main(void* a);

// The Java native methods in the fixed bootstrap dex (XcIPC, XcIPCService).
// JNI escapes "_" in a class or package name as "_1": the classes live in
// org.compile_xc, so the symbols are Java_org_compile_1xc_...
JNIEXPORT void JNICALL Java_org_compile_1xc_XcIPC_nativeConnected(JNIEnv* env, jclass c, jint id, jobject binder)
    {
    (void)c;
    if (xt_android_hook_connected)
        xt_android_hook_connected((void*)env, (int)id, (void*)binder);
    }

JNIEXPORT void JNICALL Java_org_compile_1xc_XcIPC_nativeDisconnected(JNIEnv* env, jclass c, jint id)
    {
    (void)env; (void)c;
    if (xt_android_hook_disconnected)
        xt_android_hook_disconnected((int)id);
    }

JNIEXPORT void JNICALL Java_org_compile_1xc_XcIPCService_nativeStart(JNIEnv* env, jclass c, jobject ctx)
    {
    (void)c;
    (*env)->GetJavaVM(env, &gVm);
    if (gCtx)
        (*env)->DeleteGlobalRef(env, gCtx);
    gCtx = (*env)->NewGlobalRef(env, ctx);
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_t t;
    pthread_create(&t, &attr, xt_service_main, 0);
    pthread_attr_destroy(&attr);
    }

JNIEXPORT jobject JNICALL Java_org_compile_1xc_XcIPCService_nativeBind(JNIEnv* env, jclass c, jstring name)
    {
    (void)c;
    if (!name)
        return 0;
    const char* n = (*env)->GetStringUTFChars(env, name, 0);
    if (!n)
        return 0;
    for (int i = 0; i < 2000 && !xt_android_hook_bind; i++)
        usleep(5000);
    jobject r = xt_android_hook_bind ? (jobject)xt_android_hook_bind((void*)env, n) : 0;
    (*env)->ReleaseStringUTFChars(env, name, n);
    return r;
    }

// Reassemble LINES before writing. A logcat entry is a record, not a byte
// range, so emitting whatever read() happened to return splits the output at
// arbitrary buffer boundaries — `line 65` arrives as `l` followed by `ine 65`,
// which is a difference from the program's real stdout.
static void* xt_log_pump(void* a)
    {
    int fd = (int)(long)a;
    char b[512], line[1024];
    size_t n = 0;
    ssize_t r;
    while ((r = read(fd, b, sizeof b)) > 0)
        {
        ssize_t i;
        for (i = 0; i < r; i++)
            {
            char c = b[i];
            if (c == '\n' || n == sizeof line - 1)
                {
                line[n] = 0;
                __android_log_write(ANDROID_LOG_INFO, "xcapp", line);
                n = 0;
                if (c != '\n')
                    line[n++] = c;
                }
            else
                {
                line[n++] = c;
                }
            }
        }
    if (n)
        {
        line[n] = 0;
        __android_log_write(ANDROID_LOG_INFO, "xcapp", line);
        }
    return 0;
    }

static void* xt_activity_main(void* a)
    {
    ANativeActivity* activity = (ANativeActivity*)a;
    int p[2];
    if (pipe(p) == 0)
        {
        dup2(p[1], 1);
        dup2(p[1], 2);
        setvbuf(stdout, 0, _IOLBF, 0);
        setvbuf(stderr, 0, _IONBF, 0);
        pthread_t pump;
        pthread_create(&pump, 0, xt_log_pump, (void*)(long)p[0]);
        }
    __android_log_write(ANDROID_LOG_INFO, "xcapp", "=== xc start ===");
    xt_main();
    fflush(NULL);
    usleep(200000); /* let the pump drain before the marker */
    __android_log_write(ANDROID_LOG_INFO, "xcapp", "=== xc finished ===");
    ANativeActivity_finish(activity);
    return 0;
    }

// The service process: the same program's main, with the same pipe to logcat,
// kept alive by the framework's bound <service>. XC_IPC_SERVICE=1, as in a
// Windows service, tells a one-APK program which process its main runs in.
static void* xt_service_main(void* a)
    {
    (void)a;
    setenv("XC_IPC_SERVICE", "1", 1);
    int p[2];
    if (pipe(p) == 0)
        {
        dup2(p[1], 1);
        dup2(p[1], 2);
        setvbuf(stdout, 0, _IOLBF, 0);
        setvbuf(stderr, 0, _IONBF, 0);
        pthread_t pump;
        pthread_create(&pump, 0, xt_log_pump, (void*)(long)p[0]);
        }
    __android_log_write(ANDROID_LOG_INFO, "xcapp", "=== xc start ===");
    xt_main();
    fflush(NULL);
    usleep(200000);
    __android_log_write(ANDROID_LOG_INFO, "xcapp", "=== xc finished ===");
    return 0;
    }

void ANativeActivity_onCreate(ANativeActivity* activity, void* saved, size_t savedSize)
    {
    (void)saved;
    (void)savedSize;
    gVm = activity->vm;
    if (activity->env && activity->clazz)
        gCtx = (*activity->env)->NewGlobalRef(activity->env, activity->clazz);
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_t t;
    pthread_create(&t, &attr, xt_activity_main, activity);
    pthread_attr_destroy(&attr);
    }
