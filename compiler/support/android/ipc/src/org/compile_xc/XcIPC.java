// XcIPC.java — the client side of IPC's Android transport (private:docs/Design/ipc.md).
//
// Compiled once into xc-ipc.dex by build.sh and shipped in every APK built
// with --ipc-service or --ipc-peer. A connection is a ServiceConnection whose
// callbacks cross into the native side; the rest are thin calls into the
// package manager and Context.
package org.compile_xc;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.SigningInfo;
import android.os.IBinder;
import android.os.Process;

public class XcIPC {
    public static final class Conn implements ServiceConnection {
        private final int id;
        public Conn(int id) { this.id = id; }

        @Override public void onServiceConnected(ComponentName name, IBinder service) {
            XcIPC.nativeConnected(id, service);
        }

        @Override public void onServiceDisconnected(ComponentName name) {
            XcIPC.nativeDisconnected(id);
        }

        @Override public void onNullBinding(ComponentName name) {
            XcIPC.nativeDisconnected(id);
        }

        @Override public void onBindingDied(ComponentName name) {
            XcIPC.nativeDisconnected(id);
        }
    }

    private static native void nativeConnected(int id, IBinder service);
    private static native void nativeDisconnected(int id);

    // A client's library was loaded by the framework for NativeActivity (a
    // plain dlopen, not through this app's class loader), so Java cannot see
    // its JNI entry points until the class loader has loaded it too. Loading
    // the same file again just hands back the loaded library. The meta-data
    // is read with GET_META_DATA: ApplicationInfo.metaData is null without it.
    private static boolean sLoaded = false;
    public static void load(Context ctx) {
        if (sLoaded || ctx == null) return;
        sLoaded = true;
        try {
            ApplicationInfo ai = ctx.getPackageManager().getApplicationInfo(
                    ctx.getPackageName(), PackageManager.GET_META_DATA);
            String lib = ai.metaData != null ? ai.metaData.getString("org.compile_xc.app_lib") : null;
            if (lib != null) System.loadLibrary(lib);
        } catch (Exception e) {
        }
    }

    public static ServiceConnection makeConnection(int id) {
        return new Conn(id);
    }

    // Binds to the worker's service: 1 when bindService accepted it, 0 when
    // it refused, -1 when the system refused the signature permission.
    public static int bind(Context ctx, ServiceConnection conn, String pkg) {
        load(ctx);
        try {
            Intent in = new Intent();
            in.setClassName(pkg, "org.compile_xc.XcIPCService");
            in.putExtra("org.compile_xc.name", pkg);
            return ctx.bindService(in, conn, Context.BIND_AUTO_CREATE) ? 1 : 0;
        } catch (SecurityException e) {
            return -1;
        } catch (Exception e) {
            return 0;
        }
    }

    public static void unbind(Context ctx, ServiceConnection conn) {
        try {
            ctx.unbindService(conn);
        } catch (Exception e) {
        }
    }

    public static int myUid() {
        return Process.myUid();
    }

    public static int uidForPackage(Context ctx, String pkg) {
        try {
            return ctx.getPackageManager().getPackageUid(pkg, 0);
        } catch (Exception e) {
            return -1;
        }
    }

    public static boolean sameSignature(Context ctx, int uid1, int uid2) {
        try {
            return ctx.getPackageManager().checkSignatures(uid1, uid2) == PackageManager.SIGNATURE_MATCH;
        } catch (Exception e) {
            return false;
        }
    }

    public static byte[] certForUid(Context ctx, int uid) {
        try {
            String[] pkgs = ctx.getPackageManager().getPackagesForUid(uid);
            if (pkgs == null || pkgs.length == 0) return null;
            return certForPackage(ctx, pkgs[0]);
        } catch (Exception e) {
            return null;
        }
    }

    public static byte[] certForPackage(Context ctx, String pkg) {
        try {
            PackageInfo pi = ctx.getPackageManager().getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES);
            SigningInfo si = pi.signingInfo;
            Signature[] sigs = null;
            if (si != null) {
                if (si.hasMultipleSigners()) sigs = si.getApkContentsSigners();
                else sigs = si.getSigningCertificateHistory();
            }
            if (sigs == null || sigs.length == 0) return null;
            return sigs[0].toByteArray();
        } catch (Exception e) {
            return null;
        }
    }
}
