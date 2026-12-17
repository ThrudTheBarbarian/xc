// UXFileProvider.java — UXWorkspace.openFile's file sharing: hands another app a read-only
// stream on one of this app's own files (its files, cache or external-files folders only), for
// the content:// address UXBridge.openFile makes.  Needs no support library.
//
// In a package of its own so the APK's manifest can name it (org.compile_xc.uxkit.UXFileProvider):
// manifest-fragment.xml carries that <provider> entry for `xcc --manifest-fragment`.  Compiled
// with UXBridge.java into classes.dex.
package org.compile_xc.uxkit;

public class UXFileProvider extends android.content.ContentProvider {
    @Override public boolean onCreate() { return true; }
    private java.io.File fileFor(android.net.Uri u) throws java.io.FileNotFoundException {
        java.io.File f = new java.io.File(u.getPath());
        try {
            String c = f.getCanonicalPath();
            android.content.Context ctx = getContext();
            java.io.File[] roots = { ctx.getFilesDir(), ctx.getCacheDir(), ctx.getExternalFilesDir(null) };
            for (java.io.File r : roots)
                if (r != null && c.startsWith(r.getCanonicalPath() + "/")) return f;
        } catch (java.io.IOException e) { }
        throw new java.io.FileNotFoundException(u.toString());
    }
    @Override public android.os.ParcelFileDescriptor openFile(android.net.Uri u, String mode) throws java.io.FileNotFoundException {
        return android.os.ParcelFileDescriptor.open(fileFor(u), android.os.ParcelFileDescriptor.MODE_READ_ONLY);
    }
    @Override public String getType(android.net.Uri u) { return null; }
    @Override public android.database.Cursor query(android.net.Uri u, String[] p, String s, String[] a, String o) {
        try {
            java.io.File f = fileFor(u);
            android.database.MatrixCursor c = new android.database.MatrixCursor(
                    new String[] { android.provider.OpenableColumns.DISPLAY_NAME, android.provider.OpenableColumns.SIZE });
            c.addRow(new Object[] { f.getName(), f.length() });
            return c;
        } catch (java.io.FileNotFoundException e) { return null; }
    }
    @Override public android.net.Uri insert(android.net.Uri u, android.content.ContentValues v) { return null; }
    @Override public int delete(android.net.Uri u, String s, String[] a) { return 0; }
    @Override public int update(android.net.Uri u, android.content.ContentValues v, String s, String[] a) { return 0; }
}
