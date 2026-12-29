// XcIPCService.java — the worker's <service> in an APK built with
// --ipc-service (private:docs/Design/ipc.md). It loads the app's native
// library from the manifest's org.compile_xc.ipc_lib, runs the program's
// main in the service process, and hands onBind the binder the program
// served.
package org.compile_xc;

import android.app.Service;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.IBinder;

public class XcIPCService extends Service {
    private static boolean sLoaded = false;
    private static boolean sStarted = false;
    private static native void nativeStart(Context ctx);
    private static native IBinder nativeBind(String name);

    @Override public void onCreate() {
        super.onCreate();
        if (!sLoaded) {
            try {
                String lib = getPackageManager().getServiceInfo(
                        new ComponentName(this, XcIPCService.class),
                        PackageManager.GET_META_DATA).metaData.getString("org.compile_xc.ipc_lib");
                if (lib != null) System.loadLibrary(lib);
            } catch (Exception e) {
            }
            sLoaded = true;
        }
        if (!sStarted) {
            sStarted = true;
            nativeStart(getApplicationContext());
        }
    }

    @Override public IBinder onBind(Intent intent) {
        String name = intent != null ? intent.getStringExtra("org.compile_xc.name") : null;
        return nativeBind(name);
    }
}
