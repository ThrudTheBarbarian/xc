// Apk.xc — the APK writer, in xtc. Mirrors src/xtc/link/XTApkWriter.m.
// =================================================================
//
// An APK is a ZIP with a binary-XML manifest. Neither needs the Android SDK:
// aapt2, zipalign and android.jar were replaced on the Objective-C side by
// XTApkWriter, and this is the same writer in the language the compiler is
// written in — THE RULE, applied to packaging rather than to codegen.
//
// Two pieces here, both pure byte layout:
//
//   * `ApkZip`  — stored (uncompressed) entries with CRC-32 and alignment
//                 padding written INTO the local header's extra field, which
//                 is what zipalign does after the fact.
//   * `ApkXml`  — the binary XML the framework parses: a UTF-16 string pool, a
//                 positional resource map, and the element tree.
//
// The resource map is the part that looks arbitrary and is not: attribute names
// must occupy the LOWEST string-pool indices, in the same order as the
// resource-id array, because the framework matches them by POSITION, not name.
// Interning them first is what makes that true.

#import "Foundation.xc"

// ── little-endian writers ────────────────────────────────────────────────
void apkW8(Data* d, u32 v)
    {
    d.appendByte((u8)(v & (u32)$FF));
    }
void apkW16(Data* d, u32 v)
    {
    apkW8(d, v);
    apkW8(d, v >> (u32)8);
    }
void apkW32(Data* d, u32 v)
    {
    apkW8(d, v);
    apkW8(d, v >> (u32)8);
    apkW8(d, v >> (u32)16);
    apkW8(d, v >> (u32)24);
    }
void apkAppend(Data* d, Data* src)
    {
    d.append(src);
    }

// ── CRC-32 (the ZIP polynomial, reflected) ───────────────────────────────
class Crc32
    {
    static u32 of(Data* bytes)
        {
        u32 crc = (u32)$FFFFFFFF;
        for (u32 i = (u32)0; i < bytes.length(); i = i + (u32)1)
            {
            crc = crc ^ ((u32)bytes.byteAt(i) & (u32)$FF);
            for (u32 b = (u32)0; b < (u32)8; b = b + (u32)1)
                {
                u32 mask = (u32)0 - (crc & (u32)1);
                crc = (crc >> (u32)1) ^ ((u32)$EDB88320 & mask);
                }
            }
        return crc ^ (u32)$FFFFFFFF;
        }
    }

    // ── the string pool ──────────────────────────────────────────────────────
    class ApkPool
    {
    Array* _strings; // String@
    Map* _index;     // String -> Number(index)

    void init(void)
        {
        _strings = new Array();
        _index = new Map();
        }

    Array* strings(void)
        {
        return _strings;
        }

    u32 intern(String* s)
        {
        Object* have = _index.get((Hashable*)s);
        if (have != (Object*)0)
            return ((Number*)have).asU32();
        u32 idx = _strings.count();
        _strings.add((Object*)s);
        _index.set((Hashable*)String.withString(s), (Object*)Number.withU32(idx));
        return idx;
        }

    // UTF-16 pool. Every string is length-prefixed and NUL-terminated in
    // 16-bit units, and the whole body is padded to 4.
    Data* chunk(void)
        {
        Data* offsets = new Data();
        Data* body = new Data();
        for (u32 i = (u32)0; i < _strings.count(); i = i + (u32)1)
            {
            String* s = (String*)_strings.get(i);
            apkW32(offsets, body.length());
            u32 n = s.byteLength(); // ASCII throughout, so units == bytes
            apkW16(body, n);
            for (u32 c = (u32)0; c < n; c = c + (u32)1)
                apkW16(body, (u32)s.byteAt(c));
            apkW16(body, (u32)0);
            }
        while (body.length() % (u32)4 != (u32)0)
            apkW8(body, (u32)0);
        u32 headerSize = (u32)28;
        u32 stringsStart = headerSize + offsets.length();
        Data* out = new Data();
        apkW16(out, (u32)$0001); // RES_STRING_POOL
        apkW16(out, headerSize);
        apkW32(out, headerSize + offsets.length() + body.length());
        apkW32(out, _strings.count());
        apkW32(out, (u32)0); // styleCount
        apkW32(out, (u32)0); // flags: UTF-16, unsorted
        apkW32(out, stringsStart);
        apkW32(out, (u32)0); // stylesStart
        apkAppend(out, offsets);
        apkAppend(out, body);
        return out;
        }
    }

    // ── the binary XML manifest ──────────────────────────────────────────────
    class ApkXml
    {
    // The framework matches an attribute to its resource id BY POSITION in the
    // resource map, so these two lists are one table in two halves and must
    // stay in step — and they must be the FIRST things interned, so their pool
    // indices are 0..n-1.
    static Array* attrNames(void)
        {
        Array* a = new Array();
        a.add((Object*)String.withCString("label"));
        a.add((Object*)String.withCString("name"));
        a.add((Object*)String.withCString("hasCode"));
        a.add((Object*)String.withCString("exported"));
        a.add((Object*)String.withCString("configChanges"));
        a.add((Object*)String.withCString("value"));
        a.add((Object*)String.withCString("minSdkVersion"));
        a.add((Object*)String.withCString("targetSdkVersion"));
        a.add((Object*)String.withCString("extractNativeLibs"));
        return a;
        }
    static Array* attrIds(void)
        {
        Array* a = new Array();
        a.add((Object*)Number.withU32((u32)$01010001)); // label
        a.add((Object*)Number.withU32((u32)$01010003)); // name
        a.add((Object*)Number.withU32((u32)$0101000C)); // hasCode
        a.add((Object*)Number.withU32((u32)$01010010)); // exported
        a.add((Object*)Number.withU32((u32)$0101001F)); // configChanges
        a.add((Object*)Number.withU32((u32)$01010024)); // value
        a.add((Object*)Number.withU32((u32)$0101020C)); // minSdkVersion
        a.add((Object*)Number.withU32((u32)$01010270)); // targetSdkVersion
        a.add((Object*)Number.withU32((u32)$010104EA)); // extractNativeLibs
        return a;
        }

    // The <application> attributes --manifest-attr may set: name, framework
    // resource id (from the SDK's android.jar), and whether the value is a
    // boolean (otherwise a string). Each takes a plain value; theme and icon,
    // which name resources, are not here. As the reference's settableAttrs.
    static Array* settableNames(void)
        {
        Array* a = new Array();
        a.add((Object*)String.withCString("label"));
        a.add((Object*)String.withCString("debuggable"));
        a.add((Object*)String.withCString("allowBackup"));
        a.add((Object*)String.withCString("hardwareAccelerated"));
        a.add((Object*)String.withCString("largeHeap"));
        a.add((Object*)String.withCString("usesCleartextTraffic"));
        a.add((Object*)String.withCString("resizeableActivity"));
        a.add((Object*)String.withCString("requestLegacyExternalStorage"));
        a.add((Object*)String.withCString("enableOnBackInvokedCallback"));
        return a;
        }
    static Array* settableIds(void)
        {
        Array* a = new Array();
        a.add((Object*)Number.withU32((u32)$01010001)); // label
        a.add((Object*)Number.withU32((u32)$0101000F)); // debuggable
        a.add((Object*)Number.withU32((u32)$01010280)); // allowBackup
        a.add((Object*)Number.withU32((u32)$010102D3)); // hardwareAccelerated
        a.add((Object*)Number.withU32((u32)$0101035A)); // largeHeap
        a.add((Object*)Number.withU32((u32)$010104EC)); // usesCleartextTraffic
        a.add((Object*)Number.withU32((u32)$010104F6)); // resizeableActivity
        a.add((Object*)Number.withU32((u32)$01010603)); // requestLegacyExternalStorage
        a.add((Object*)Number.withU32((u32)$0101066C)); // enableOnBackInvokedCallback
        return a;
        }
    static i32 settableIndex(String* name)
        {
        Array* n = settableNames();
        for (u32 i = (u32)0; i < n.count(); i = i + (u32)1)
            if (((String*)n.get(i)).equals(name))
                return (i32)i;
        return (i32)-1;
        }

    // `--manifest-attr name=value`: 0 when the writer can set it on
    // <application>, else the error to report.
    static String* manifestAttrError(String* spec)
        {
        u32 eq = spec.byteIndexOf(String.withCString("="));
        if (eq == (u32)$FFFFFFFF || eq == (u32)0)
            {
            String* m = String.withCString("--manifest-attr wants name=value, not '");
            m.append(spec);
            m.appendCString("'");
            return m;
            }
        String* k = spec.substringBytes((u32)0, eq);
        String* v = spec.substringFromByte(eq + (u32)1);
        i32 at = settableIndex(k);
        if (at < (i32)0)
            {
            String* m = String.withCString("--manifest-attr: <application> has no attribute '");
            m.append(k);
            m.appendCString("' it can set; it takes ");
            Array* n = settableNames();
            for (u32 i = (u32)0; i < n.count(); i = i + (u32)1)
                {
                if (i > (u32)0) m.appendCString(", ");
                m.append((String*)n.get(i));
                }
            return m;
            }
        if (at > (i32)0 && !v.equals(String.withCString("true")) && !v.equals(String.withCString("false")))
            {
            String* m = String.withCString("--manifest-attr: ");
            m.append(k);
            m.appendCString(" takes true or false, not '");
            m.append(v);
            m.appendCString("'");
            return m;
            }
        return (String*)0;
        }

    static void attr(Data* d, u32 ns, u32 name, u32 raw, u32 ty, u32 data)
        {
        apkW32(d, ns);
        apkW32(d, name);
        apkW32(d, raw);
        apkW16(d, (u32)8);
        apkW8(d, (u32)0);
        apkW8(d, ty);
        apkW32(d, data);
        }

    static Array* apkRow(u32 id, u32 name, u32 raw, u32 ty, u32 data)
        {
        Array* r = new Array();
        r.add((Object*)Number.withU32(id));
        r.add((Object*)Number.withU32(name));
        r.add((Object*)Number.withU32(raw));
        r.add((Object*)Number.withU32(ty));
        r.add((Object*)Number.withU32(data));
        return r;
        }

    static void startElem(Data* out, u32 nsIdx, u32 nameIdx, Data* attrs, u32 n)
        {
        apkW16(out, (u32)$0102); // RES_XML_START_ELEM
        apkW16(out, (u32)16);
        apkW32(out, (u32)36 + attrs.length());
        apkW32(out, (u32)0);         // lineNumber
        apkW32(out, (u32)$FFFFFFFF); // comment
        apkW32(out, nsIdx);
        apkW32(out, nameIdx);
        apkW16(out, (u32)20); // attributeStart
        apkW16(out, (u32)20); // attributeSize
        apkW16(out, n);
        apkW16(out, (u32)0);
        apkW16(out, (u32)0);
        apkW16(out, (u32)0);
        apkAppend(out, attrs);
        }

    static void endElem(Data* out, u32 nsIdx, u32 nameIdx)
        {
        apkW16(out, (u32)$0103); // RES_XML_END_ELEM
        apkW16(out, (u32)16);
        apkW32(out, (u32)24);
        apkW32(out, (u32)0);
        apkW32(out, (u32)$FFFFFFFF);
        apkW32(out, nsIdx);
        apkW32(out, nameIdx);
        }

    // A --uses-permission name as the manifest writes it: a bare name is one of
    // the platform's (INTERNET is android.permission.INTERNET), a dotted one
    // is used as given. 0 when it is no name at all (#1134).
    static String* permissionName(String* n)
        {
        if (n == (String*)0 || n.byteLength() == (u32)0)
            return (String*)0;
        for (u32 i = (u32)0; i < n.byteLength(); i = i + (u32)1)
            {
            u8 c = n.byteAt(i);
            bool ok = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9')
                      || c == (u8)'_' || c == (u8)'.';
            if (!ok)
                return (String*)0;
            }
        if (n.byteIndexOf(String.withCString(".")) != String.notFound())
            return n;
        String* full = String.withCString("android.permission.");
        full.append(n);
        return full;
        }

    // `hasCode` must be true whenever a classes.dex rides: ART SKIPS the dex
    // entirely when the manifest says false, which is indistinguishable from a
    // dex that failed to load (uxkit/031).
    // `appLib` is the app's own library (lib<appLib>.so), written always as
    // <meta-data android:name="org.compile_xc.app_lib"> in <application>
    // (#1229): android.app.lib_name names what NativeActivity loads first,
    // which --lib-name makes a shim, and the package's last label need not be
    // the library's name since --bundle-id.
    static Data* manifest(String* pkg, String* libName, String* appLib, String* label,
                           u32 minSdk, u32 targetSdk, bool hasCode, Array* extras, Array* perms, Array* frags,
                           String* ipcService, String* ipcPeer)
        {
        // --manifest-attr name=value, checked by manifestAttrError (a later
        // one wins). `label` replaces the default label, on the activity too,
        // which is the name the launcher shows; every other one joins
        // <application>.
        Map* set = new Map();
        Array* order = new Array();
        for (u32 i = (u32)0; i < extras.count(); i = i + (u32)1)
            {
            String* e = (String*)extras.get(i);
            u32 eq = e.byteIndexOf(String.withCString("="));
            String* k = e.substringBytes((u32)0, eq);
            if (set.get((Hashable*)k) == (Object*)0) order.add((Object*)k);
            set.set((Hashable*)k, (Object*)e.substringFromByte(eq + (u32)1));
            }
        if (set.get((Hashable*)String.withCString("label")) != (Object*)0)
            label = (String*)set.get((Hashable*)String.withCString("label"));
        // The attribute table: the eight this manifest always uses, and the
        // extras, in ascending resource-id order (the resource map is
        // positional).
        Array* tNames = attrNames();
        Array* tIds = attrIds();
        Array* appExtras = new Array(); // indices into the settable table
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            String* k = (String*)order.get(i);
            if (k.equals(String.withCString("label"))) continue;
            i32 at = settableIndex(k);
            tNames.add((Object*)k);
            tIds.add(settableIds().get((u32)at));
            appExtras.add((Object*)Number.withU32((u32)at));
            }
        // --ipc-service: the signature permission and <service> attributes.
        // One APK serving and using its own service: the service runs in its
        // own :ipc process, apart from the activity's main.
        bool ipcOwn = ipcService != (String*)0 && ipcService.byteLength() > (u32)0
                   && ipcPeer != (String*)0 && ipcPeer.byteLength() > (u32)0
                   && ipcService.equals(ipcPeer);
        if (ipcService != (String*)0 && ipcService.byteLength() > (u32)0) {
            tNames.add((Object*)String.withCString("permission"));
            tIds.add((Object*)Number.withU32((u32)$01010006));
            tNames.add((Object*)String.withCString("protectionLevel"));
            tIds.add((Object*)Number.withU32((u32)$01010009));
        }
        if (ipcOwn) {
            tNames.add((Object*)String.withCString("process"));
            tIds.add((Object*)Number.withU32((u32)$01010011));
        }
        // …and each attribute a --manifest-fragment element uses (#1671).
        ApkFragment.collectAttrs(frags, tNames, tIds);
        for (u32 i = (u32)1; i < tIds.count(); i = i + (u32)1)
            for (u32 j = i; j > (u32)0 && ((Number*)tIds.get(j - (u32)1)).asU32() > ((Number*)tIds.get(j)).asU32(); j = j - (u32)1)
                {
                Object* x = tIds.get(j); tIds.set(j, tIds.get(j - (u32)1)); tIds.set(j - (u32)1, x);
                Object* y = tNames.get(j); tNames.set(j, tNames.get(j - (u32)1)); tNames.set(j - (u32)1, y);
                }
        ApkPool* p = new ApkPool();
        for (u32 i = (u32)0; i < tNames.count(); i = i + (u32)1)
            p.intern((String*)tNames.get(i)); // indices 0..n-1, in order

        String* NS = String.withCString("http://schemas.android.com/apk/res/android");
        u32 sManifest = p.intern(String.withCString("manifest"));
        u32 sUsesSdk = p.intern(String.withCString("uses-sdk"));
        u32 sApp = p.intern(String.withCString("application"));
        u32 sActivity = p.intern(String.withCString("activity"));
        u32 sMeta = p.intern(String.withCString("meta-data"));
        u32 sFilter = p.intern(String.withCString("intent-filter"));
        u32 sAction = p.intern(String.withCString("action"));
        u32 sCategory = p.intern(String.withCString("category"));
        u32 sAndroid = p.intern(String.withCString("android"));
        u32 sNsUri = p.intern(NS);
        u32 sPackage = p.intern(String.withCString("package"));
        u32 sPkg = p.intern(pkg);
        u32 sLabel = p.intern(label);
        u32 sLib = p.intern(libName);
        u32 sNative = p.intern(String.withCString("android.app.NativeActivity"));
        u32 sLibName = p.intern(String.withCString("android.app.lib_name"));
        u32 sMain = p.intern(String.withCString("android.intent.action.MAIN"));
        u32 sLauncher = p.intern(String.withCString("android.intent.category.LAUNCHER"));

        u32 NONE = (u32)$FFFFFFFF;
        u32 T_STR = (u32)$03;
        u32 T_DEC = (u32)$10;
        u32 T_BOOL = (u32)$12;
        u32 aLabel = p.intern(String.withCString("label"));
        u32 aName = p.intern(String.withCString("name"));
        u32 aHasCode = p.intern(String.withCString("hasCode"));
        u32 aExported = p.intern(String.withCString("exported"));
        u32 aConfigChanges = p.intern(String.withCString("configChanges"));
        u32 aValue = p.intern(String.withCString("value"));
        u32 aMinSdk = p.intern(String.withCString("minSdkVersion"));
        u32 aTgtSdk = p.intern(String.withCString("targetSdkVersion"));
        u32 aExtract = p.intern(String.withCString("extractNativeLibs"));
        // --uses-permission (#1134): interned after everything else, and only
        // when there is one, so a manifest without stays byte for byte as it was.
        u32 sUsesPerm = NONE;
        Array* sPerms = new Array();
        bool hasPeer = ipcPeer != (String*)0 && ipcPeer.byteLength() > (u32)0;
        if (perms.count() > (u32)0 || hasPeer)
            {
            sUsesPerm = p.intern(String.withCString("uses-permission"));
            for (u32 i = (u32)0; i < perms.count(); i = i + (u32)1)
                sPerms.add((Object*)Number.withU32(p.intern((String*)perms.get(i))));
            }
        if (hasPeer)
            {
            String* pp = String.withString(ipcPeer);
            pp.appendCString(".XC_IPC");
            sPerms.add((Object*)Number.withU32(p.intern(pp)));
            }
        // --ipc-service / --ipc-peer: interned only when given.
        u32 sIpcPerm = NONE, sIpcPermName = NONE, sIpcService = NONE, sIpcLibKey = NONE,
            sQueries = NONE, sIpcPkg = NONE, sIpcProcess = NONE;
        u32 aPerm = (u32)0, aProt = (u32)0, aProcess = (u32)0;
        if (ipcService != (String*)0 && ipcService.byteLength() > (u32)0) {
            sIpcPerm = p.intern(String.withCString("permission"));
            String* pn = String.withString(ipcService);
            pn.appendCString(".XC_IPC");
            sIpcPermName = p.intern(pn);
            sIpcService = p.intern(String.withCString("org.compile_xc.XcIPCService"));
            sIpcLibKey = p.intern(String.withCString("org.compile_xc.ipc_lib"));
            aPerm = p.intern(String.withCString("permission"));
            aProt = p.intern(String.withCString("protectionLevel"));
            if (ipcOwn) {
                sIpcProcess = p.intern(String.withCString(":ipc"));
                aProcess = p.intern(String.withCString("process"));
            }
        }
        if (ipcPeer != (String*)0 && ipcPeer.byteLength() > (u32)0) {
            sQueries = p.intern(String.withCString("queries"));
            sIpcPkg = p.intern(ipcPeer);
        }
        u32 sAppLibKey = p.intern(String.withCString("org.compile_xc.app_lib"));
        u32 sAppLib = p.intern(appLib);

        Data* body = new Data();
        // namespace open
        apkW16(body, (u32)$0100);
        apkW16(body, (u32)16);
        apkW32(body, (u32)24);
        apkW32(body, (u32)0);
        apkW32(body, NONE);
        apkW32(body, sAndroid);
        apkW32(body, sNsUri);

        Data* a = new Data();
        attr(a, NONE, sPackage, sPkg, T_STR, sPkg);
        startElem(body, NONE, sManifest, a, (u32)1);

        a = new Data();
        attr(a, sNsUri, aMinSdk, NONE, T_DEC, minSdk);
        attr(a, sNsUri, aTgtSdk, NONE, T_DEC, targetSdk);
        startElem(body, NONE, sUsesSdk, a, (u32)2);
        endElem(body, NONE, sUsesSdk);

        // <uses-permission android:name="..."/>, one per --uses-permission.
        for (u32 i = (u32)0; i < sPerms.count(); i = i + (u32)1)
            {
            u32 sp = ((Number*)sPerms.get(i)).asU32();
            a = new Data();
            attr(a, sNsUri, aName, sp, T_STR, sp);
            startElem(body, NONE, sUsesPerm, a, (u32)1);
            endElem(body, NONE, sUsesPerm);
            }

        // --ipc-service: <permission android:name="<pkg>.XC_IPC"
        // android:protectionLevel="signature"/>; --ipc-peer: <queries>.
        if (ipcService != (String*)0 && ipcService.byteLength() > (u32)0) {
            a = new Data();
            attr(a, sNsUri, aName, sIpcPermName, T_STR, sIpcPermName);
            attr(a, sNsUri, aProt, NONE, (u32)$11, (u32)2);
            startElem(body, NONE, sIpcPerm, a, (u32)2);
            endElem(body, NONE, sIpcPerm);
        }
        if (ipcPeer != (String*)0 && ipcPeer.byteLength() > (u32)0) {
            startElem(body, NONE, sQueries, new Data(), (u32)0);
            a = new Data();
            attr(a, sNsUri, aName, sIpcPkg, T_STR, sIpcPkg);
            startElem(body, NONE, sPackage, a, (u32)1);
            endElem(body, NONE, sPackage);
            endElem(body, NONE, sQueries);
        }

        // Every attribute in ascending resource-id order: label, hasCode,
        // extractNativeLibs and the extras. Each row: id, name, raw, type, data.
        Array* rows = new Array();
        rows.add((Object*)apkRow((u32)$01010001, aLabel, sLabel, T_STR, sLabel));
        rows.add((Object*)apkRow((u32)$0101000C, aHasCode, NONE, T_BOOL, hasCode ? (u32)$FFFFFFFF : (u32)0));
        rows.add((Object*)apkRow((u32)$010104EA, aExtract, NONE, T_BOOL, (u32)$FFFFFFFF));
        for (u32 i = (u32)0; i < appExtras.count(); i = i + (u32)1)
            {
            u32 at = ((Number*)appExtras.get(i)).asU32();
            String* k = (String*)settableNames().get(at);
            u32 id = ((Number*)settableIds().get(at)).asU32();
            String* v = (String*)set.get((Hashable*)k);
            u32 nameIdx = p.intern(k);
            if (at > (u32)0)
                rows.add((Object*)apkRow(id, nameIdx, NONE, T_BOOL, v.equals(String.withCString("true")) ? (u32)$FFFFFFFF : (u32)0));
            else
                {
                u32 sv = p.intern(v);
                rows.add((Object*)apkRow(id, nameIdx, sv, T_STR, sv));
                }
            }
        for (u32 i = (u32)1; i < rows.count(); i = i + (u32)1)
            for (u32 j = i; j > (u32)0 && ((Number*)((Array*)rows.get(j - (u32)1)).get((u32)0)).asU32() > ((Number*)((Array*)rows.get(j)).get((u32)0)).asU32(); j = j - (u32)1)
                {
                Object* x = rows.get(j); rows.set(j, rows.get(j - (u32)1)); rows.set(j - (u32)1, x);
                }
        a = new Data();
        for (u32 i = (u32)0; i < rows.count(); i = i + (u32)1)
            {
            Array* r = (Array*)rows.get(i);
            attr(a, sNsUri, ((Number*)r.get((u32)1)).asU32(), ((Number*)r.get((u32)2)).asU32(),
                 ((Number*)r.get((u32)3)).asU32(), ((Number*)r.get((u32)4)).asU32());
            }
        startElem(body, NONE, sApp, a, rows.count());

        a = new Data();
        attr(a, sNsUri, aName, sAppLibKey, T_STR, sAppLibKey);
        attr(a, sNsUri, aValue, sAppLib, T_STR, sAppLib);
        startElem(body, NONE, sMeta, a, (u32)2);
        endElem(body, NONE, sMeta);

        a = new Data();
        attr(a, sNsUri, aLabel, sLabel, T_STR, sLabel);
        attr(a, sNsUri, aName, sNative, T_STR, sNative);
        attr(a, sNsUri, aExported, NONE, T_BOOL, (u32)$FFFFFFFF);
        // configChanges (#1264): a rotation, a screen-size or layout change, a
        // hardware keyboard and a dark-mode switch reach the running program
        // (onConfigurationChanged) instead of recreating the NativeActivity,
        // which would restart it. orientation (0x80) | screenSize (0x400) |
        // screenLayout (0x100) | smallestScreenSize (0x800) | keyboardHidden
        // (0x20) | uiMode (0x200), a hex integer as aapt2 writes it.
        attr(a, sNsUri, aConfigChanges, NONE, (u32)$11, (u32)$FA0);
        startElem(body, NONE, sActivity, a, (u32)4);

        a = new Data();
        attr(a, sNsUri, aName, sLibName, T_STR, sLibName);
        attr(a, sNsUri, aValue, sLib, T_STR, sLib);
        startElem(body, NONE, sMeta, a, (u32)2);
        endElem(body, NONE, sMeta);

        startElem(body, NONE, sFilter, new Data(), (u32)0);
        a = new Data();
        attr(a, sNsUri, aName, sMain, T_STR, sMain);
        startElem(body, NONE, sAction, a, (u32)1);
        endElem(body, NONE, sAction);
        a = new Data();
        attr(a, sNsUri, aName, sLauncher, T_STR, sLauncher);
        startElem(body, NONE, sCategory, a, (u32)1);
        endElem(body, NONE, sCategory);
        endElem(body, NONE, sFilter);

        endElem(body, NONE, sActivity);
        if (ipcService != (String*)0 && ipcService.byteLength() > (u32)0) {
            a = new Data();
            attr(a, sNsUri, aName, sIpcService, T_STR, sIpcService);
            attr(a, sNsUri, aPerm, sIpcPermName, T_STR, sIpcPermName);
            attr(a, sNsUri, aExported, NONE, T_BOOL, (u32)$FFFFFFFF);
            if (ipcOwn)
                attr(a, sNsUri, aProcess, sIpcProcess, T_STR, sIpcProcess);
            u32 sServiceTag = p.intern(String.withCString("service"));
            startElem(body, NONE, sServiceTag, a, ipcOwn ? (u32)4 : (u32)3);
            a = new Data();
            attr(a, sNsUri, aName, sIpcLibKey, T_STR, sIpcLibKey);
            u32 sIpcLib = p.intern(appLib);
            attr(a, sNsUri, aValue, sIpcLib, T_STR, sIpcLib);
            startElem(body, NONE, sMeta, a, (u32)2);
            endElem(body, NONE, sMeta);
            endElem(body, NONE, sServiceTag);
        }
        // The --manifest-fragment elements, after the activity (#1671).
        for (u32 i = (u32)0; i < frags.count(); i = i + (u32)1)
            ApkFragment.emit(body, p, sNsUri, (ApkFragElem*)frags.get(i));
        endElem(body, NONE, sApp);
        endElem(body, NONE, sManifest);
        // namespace close
        apkW16(body, (u32)$0101);
        apkW16(body, (u32)16);
        apkW32(body, (u32)24);
        apkW32(body, (u32)0);
        apkW32(body, NONE);
        apkW32(body, sAndroid);
        apkW32(body, sNsUri);

        Data* pool = p.chunk();
        Array* ids = tIds;
        Data* map = new Data();
        apkW16(map, (u32)$0180); // RES_XML_RESOURCE_MAP
        apkW16(map, (u32)8);
        apkW32(map, (u32)8 + (u32)4 * ids.count());
        for (u32 i = (u32)0; i < ids.count(); i = i + (u32)1)
            apkW32(map, ((Number*)ids.get(i)).asU32());

        Data* out = new Data();
        apkW16(out, (u32)$0003); // RES_XML
        apkW16(out, (u32)8);
        apkW32(out, (u32)8 + pool.length() + map.length() + body.length());
        apkAppend(out, pool);
        apkAppend(out, map);
        apkAppend(out, body);
        return out;
        }
    }

    // ── the ZIP ──────────────────────────────────────────────────────────────
    class ApkEntry
    {
    String* name;
    Data* data; // the entry's bytes
    static ApkEntry* with(String* n, Data* d)
        {
        ApkEntry* e = new ApkEntry();
        e.name = n;
        e.data = d;
        return e;
        }
    void init(void)
        {
        }
    }

    class ApkZip
    {
    // Every entry is STORED. Alignment padding goes in the local header's
    // EXTRA field so the file never has to be rewritten — which is all
    // zipalign does, after the fact.
    //
    // A library the loader mmaps needs the full page alignment; everything else
    // still gets 4, which is what `zipalign -c -p 4` checks. Aligning only the
    // .so left the manifest and the dex at odd offsets, and every package this
    // writer produced failed that check.
    static Data* build(Array* entries, u32 alignment, String* alignSuffix)
        {
        Data* out = new Data();
        Data* central = new Data();
        u32 count = (u32)0;

        for (u32 i = (u32)0; i < entries.count(); i = i + (u32)1)
            {
            ApkEntry* e = (ApkEntry*)entries.get(i);
            u32 crc = Crc32.of(e.data);
            u32 localOff = out.length();
            u32 nameLen = e.name.byteLength();

            u32 want = (u32)4;
            if (alignSuffix != (String*)0 && alignment > (u32)1 && e.name.hasSuffix(alignSuffix))
                want = alignment;
            u32 extraLen = (u32)0;
            if (want > (u32)1)
                {
                u32 dataAt = localOff + (u32)30 + nameLen;
                extraLen = (want - (dataAt % want)) % want;
                }

            apkW32(out, (u32)$04034B50); // local file header
            apkW16(out, (u32)20);        // version needed
            apkW16(out, (u32)0);         // flags
            apkW16(out, (u32)0);         // method 0 = stored
            // Fixed mtime/mdate, so two builds of one input give one file.
            apkW16(out, (u32)0);
            apkW16(out, (u32)0);
            apkW32(out, crc);
            apkW32(out, e.data.length());
            apkW32(out, e.data.length());
            apkW16(out, nameLen);
            apkW16(out, extraLen);
            for (u32 c = (u32)0; c < nameLen; c = c + (u32)1)
                apkW8(out, (u32)e.name.byteAt(c));
            for (u32 c = (u32)0; c < extraLen; c = c + (u32)1)
                apkW8(out, (u32)0);
            apkAppend(out, e.data);

            apkW32(central, (u32)$02014B50); // central directory entry
            apkW16(central, (u32)20);
            apkW16(central, (u32)20);
            apkW16(central, (u32)0);
            apkW16(central, (u32)0);
            apkW16(central, (u32)0);
            apkW16(central, (u32)0);
            apkW32(central, crc);
            apkW32(central, e.data.length());
            apkW32(central, e.data.length());
            apkW16(central, nameLen);
            apkW16(central, (u32)0); // extra (central copy)
            apkW16(central, (u32)0); // comment
            apkW16(central, (u32)0); // disk
            apkW16(central, (u32)0); // internal attrs
            apkW32(central, (u32)0); // external attrs
            apkW32(central, localOff);
            for (u32 c = (u32)0; c < nameLen; c = c + (u32)1)
                apkW8(central, (u32)e.name.byteAt(c));
            count = count + (u32)1;
            }

        u32 centralOff = out.length();
        apkAppend(out, central);
        apkW32(out, (u32)$06054B50); // end of central directory
        apkW16(out, (u32)0);
        apkW16(out, (u32)0);
        apkW16(out, count);
        apkW16(out, count);
        apkW32(out, central.length());
        apkW32(out, centralOff);
        apkW16(out, (u32)0); // comment length
        return out;
        }
    }

    // ── manifest fragments (#1671) ───────────────────────────────────────────
    // `--manifest-fragment <file>`: XML elements that go inside <application>
    // (a <provider>, <service>, <receiver>, <meta-data>, another <activity>),
    // so a library that needs one can ship it beside its .so. Read by a small
    // XML reader (elements, attributes, comments; no text, DTD or CDATA),
    // then each attribute is encoded as aapt2 would from the framework's
    // attribute table (support/arm64/android-attrs.txt, made from android.jar
    // by tools/gen-android-attrs.sh): its resource id, and its value typed by
    // the attribute's format. As the reference's XTApkFragment.

    class ApkFragAttr
    {
    String* qname;  // as written: android:name
    String* local;  // name
    String* value;  // entities decoded, ${package} not yet replaced
    u32 line;
    u32 id;         // the framework's resource id
    u32 ty;         // the value's type (string, boolean, decimal, hex)
    u32 data;       // a non-string value
    bool isStr;
    }

    class ApkFragElem
    {
    String* name;
    u32 line;
    Array* attrs;   // ApkFragAttr@, in the order written
    Array* kids;    // ApkFragElem@
    }

    // One framework attribute: its resource id, formats (`string|integer`)
    // and, for an enum or flags attribute, its symbols.
    class ApkAttrInfo
    {
    u32 id;
    String* formats;
    Map* syms;      // String -> Number

    bool takes(string f)
        {
        Array* fs = formats.splitOnByte((u8)'|');
        for (u32 i = (u32)0; i < fs.count(); i = i + (u32)1)
            if (((String*)fs.get(i)).equals(String.withCString(f)))
                return true;
        return false;
        }
    }

    class ApkFragment
    {
    String* _t;
    String* _file;
    u32 _i;
    u32 _line;
    String* _err;
    Array* _roots;   // the top-level elements, when _err is 0

    String* error(void) { return _err; }
    Array* roots(void) { return _roots; }

    // ---- the reader ----
    void fail(String* m)
        {
        if (_err != (String*)0) return;
        _err = String.withFormat("%s:%u: ", _file.cString(), _line);
        _err.append(m);
        }
    bool atEnd(void) { return _i >= _t.byteLength() || _err != (String*)0; }
    u8 peek(u32 k) { return _i + k < _t.byteLength() ? _t.byteAt(_i + k) : (u8)0; }
    bool looking(string s)
        {
        String* w = String.withCString(s);
        if (_i + w.byteLength() > _t.byteLength()) return false;
        return _t.substringBytes(_i, w.byteLength()).equals(w);
        }
    void bump(void)
        {
        if (_t.byteAt(_i) == (u8)'\n') _line = _line + (u32)1;
        _i = _i + (u32)1;
        }
    static bool space(u8 c) { return c == (u8)' ' || c == (u8)'\t' || c == (u8)'\n' || c == (u8)'\r'; }
    static bool nameStart(u8 c) { return (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || c == (u8)'_' || c == (u8)':'; }
    static bool nameChar(u8 c) { return ApkFragment.nameStart(c) || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'-' || c == (u8)'.'; }
    void skipSpace(void) { while (!atEnd() && ApkFragment.space(peek((u32)0))) bump(); }

    // Spaces, comments and (before the first element) an XML declaration.
    void skipMisc(bool decl)
        {
        while (!atEnd())
            {
            skipSpace();
            if (looking("<!--"))
                {
                u32 at = _t.byteIndexOf(String.withCString("-->"), _i + (u32)4);
                if (at == String.notFound()) { fail(String.withCString("a comment is not closed")); return; }
                while (_i < at + (u32)3) bump();
                continue;
                }
            if (decl && looking("<?xml"))
                {
                u32 at = _t.byteIndexOf(String.withCString("?>"), _i);
                if (at == String.notFound()) { fail(String.withCString("the XML declaration is not closed")); return; }
                while (_i < at + (u32)2) bump();
                decl = false;
                continue;
                }
            return;
            }
        }

    String* readName(void)
        {
        u32 s = _i;
        if (atEnd() || !ApkFragment.nameStart(peek((u32)0))) { fail(String.withCString("expected a name")); return (String*)0; }
        while (!atEnd() && ApkFragment.nameChar(peek((u32)0))) bump();
        return _t.substringBytes(s, _i - s);
        }

    // An attribute value with its entities decoded; ASCII only (the manifest's
    // string pool is written as ASCII).
    String* readValue(void)
        {
        u8 q = peek((u32)0);
        if (q != (u8)'"' && q != (u8)'\'') { fail(String.withCString("an attribute value must be quoted")); return (String*)0; }
        bump();
        String* v = new String();
        while (true)
            {
            if (atEnd()) { fail(String.withCString("an attribute value is not closed")); return (String*)0; }
            u8 c = peek((u32)0);
            if (c == q) { bump(); return v; }
            if (c == (u8)'<') { fail(String.withCString("'<' in an attribute value")); return (String*)0; }
            if (c >= (u8)$80) { fail(String.withCString("an attribute value must be ASCII")); return (String*)0; }
            if (c != (u8)'&') { v.appendByte(c); bump(); continue; }
            u32 semi = _t.byteIndexOf(String.withCString(";"), _i);
            if (semi == String.notFound() || semi - _i > (u32)10) { fail(String.withCString("a bare '&' in an attribute value (write &amp;)")); return (String*)0; }
            String* ent = _t.substringBytes(_i + (u32)1, semi - _i - (u32)1);
            u32 code = (u32)0;
            if (ent.equals(String.withCString("amp"))) code = (u32)'&';
            else if (ent.equals(String.withCString("lt"))) code = (u32)'<';
            else if (ent.equals(String.withCString("gt"))) code = (u32)'>';
            else if (ent.equals(String.withCString("quot"))) code = (u32)'"';
            else if (ent.equals(String.withCString("apos"))) code = (u32)'\'';
            else if (ent.byteLength() > (u32)1 && ent.byteAt((u32)0) == (u8)'#')
                {
                bool hex = ent.byteAt((u32)1) == (u8)'x';
                String* digits = ent.substringFromByte(hex ? (u32)2 : (u32)1);
                i64 n = ApkFragment.number(digits, hex);
                if (n < (i64)1 || n > (i64)127) { fail(String.withFormat("'&%s;' is not an ASCII character", ent.cString())); return (String*)0; }
                code = (u32)n;
                }
            else { fail(String.withFormat("unknown entity '&%s;'", ent.cString())); return (String*)0; }
            v.appendByte((u8)code);
            while (_i <= semi) bump();
            }
        return v;
        }

    // Decimal or hex digits, or -1 when there are none or another character.
    static i64 number(String* s, bool hex)
        {
        if (s.byteLength() == (u32)0 || s.byteLength() > (u32)10) return (i64)-1;
        i64 n = (i64)0;
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            {
            u8 c = s.byteAt(i);
            i64 dv = (i64)-1;
            if (c >= (u8)'0' && c <= (u8)'9') dv = (i64)(c - (u8)'0');
            else if (hex && c >= (u8)'a' && c <= (u8)'f') dv = (i64)(c - (u8)'a') + (i64)10;
            else if (hex && c >= (u8)'A' && c <= (u8)'F') dv = (i64)(c - (u8)'A') + (i64)10;
            if (dv < (i64)0) return (i64)-1;
            n = n * (hex ? (i64)16 : (i64)10) + dv;
            }
        return n;
        }

    ApkFragElem* readElement(void)
        {
        u32 line = _line;
        bump(); // '<'
        ApkFragElem* e = new ApkFragElem();
        e.line = line;
        e.name = readName();
        e.attrs = new Array();
        e.kids = new Array();
        if (_err != (String*)0) return (ApkFragElem*)0;
        while (true)
            {
            bool sp = !atEnd() && ApkFragment.space(peek((u32)0));
            skipSpace();
            if (atEnd()) { fail(String.withFormat("<%s> is not closed", e.name.cString())); return (ApkFragElem*)0; }
            if (looking("/>")) { bump(); bump(); return e; }
            if (peek((u32)0) == (u8)'>') { bump(); break; }
            if (!sp) { fail(String.withFormat("expected a space between attributes in <%s>", e.name.cString())); return (ApkFragElem*)0; }
            ApkFragAttr* a = new ApkFragAttr();
            a.line = _line;
            a.qname = readName();
            if (_err != (String*)0) return (ApkFragElem*)0;
            skipSpace();
            if (peek((u32)0) != (u8)'=') { fail(String.withFormat("attribute '%s' has no value", a.qname.cString())); return (ApkFragElem*)0; }
            bump();
            skipSpace();
            a.value = readValue();
            if (_err != (String*)0) return (ApkFragElem*)0;
            for (u32 k = (u32)0; k < e.attrs.count(); k = k + (u32)1)
                if (((ApkFragAttr*)e.attrs.get(k)).qname.equals(a.qname))
                    { fail(String.withFormat("<%s> has attribute '%s' twice", e.name.cString(), a.qname.cString())); return (ApkFragElem*)0; }
            e.attrs.add((Object*)a);
            }
        // Content: elements, spaces and comments, then the end tag.
        while (true)
            {
            skipMisc(false);
            if (atEnd()) { fail(String.withFormat("<%s> is not closed", e.name.cString())); return (ApkFragElem*)0; }
            if (looking("</"))
                {
                bump(); bump();
                String* n = readName();
                if (_err != (String*)0) return (ApkFragElem*)0;
                if (!n.equals(e.name)) { fail(String.withFormat("</%s> closes <%s>", n.cString(), e.name.cString())); return (ApkFragElem*)0; }
                skipSpace();
                if (peek((u32)0) != (u8)'>') { fail(String.withFormat("</%s> is not closed", n.cString())); return (ApkFragElem*)0; }
                bump();
                return e;
                }
            if (looking("<!") || looking("<?")) { fail(String.withCString("a DTD, CDATA section or processing instruction is not taken in a manifest fragment")); return (ApkFragElem*)0; }
            if (peek((u32)0) == (u8)'<') { ApkFragElem* k = readElement(); if (k == (ApkFragElem*)0) return k; e.kids.add((Object*)k); continue; }
            fail(String.withFormat("text in <%s>: a manifest element holds only elements", e.name.cString()));
            return (ApkFragElem*)0;
            }
        return e;
        }

    // A fragment read: its top-level elements (roots()), or error().
    static ApkFragment* read(String* text, String* file)
        {
        ApkFragment* r = new ApkFragment();
        r._t = text; r._file = file; r._i = (u32)0; r._line = (u32)1; r._err = (String*)0;
        Array* out = new Array();
        r.skipMisc(true);
        while (!r.atEnd())
            {
            if (r.looking("<!") || r.looking("<?") || r.looking("</") || r.peek((u32)0) != (u8)'<')
                { r.fail(String.withCString("expected an element")); break; }
            ApkFragElem* e = r.readElement();
            if (e == (ApkFragElem*)0) break;
            out.add((Object*)e);
            r.skipMisc(false);
            }
        if (r._err == (String*)0 && out.count() == (u32)0)
            { r._line = (u32)1; r.fail(String.withCString("no elements")); }
        r._roots = out;
        return r;
        }

    // ---- the attribute table ----
    static Map* attrTable(String* text)
        {
        Map* m = new Map();
        Array* lines = text.splitOnByte((u8)'\n');
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            if (l.byteLength() == (u32)0 || l.byteAt((u32)0) == (u8)'#') continue;
            Array* w = l.splitOnByte((u8)' ');
            if (w.count() < (u32)3) continue;
            ApkAttrInfo* info = new ApkAttrInfo();
            String* id = (String*)w.get((u32)1);
            info.id = (u32)ApkFragment.number(id.substringFromByte((u32)2), true);
            info.formats = (String*)w.get((u32)2);
            info.syms = new Map();
            for (u32 k = (u32)3; k < w.count(); k = k + (u32)1)
                {
                String* s = (String*)w.get(k);
                u32 eq = s.byteIndexOf(String.withCString("="));
                if (eq == String.notFound()) continue;
                info.syms.set((Hashable*)s.substringBytes((u32)0, eq),
                              (Object*)Number.withU32((u32)ApkFragment.number(s.substringFromByte(eq + (u32)3), true)));
                }
            m.set((Hashable*)w.get((u32)0), (Object*)info);
            }
        return m;
        }

    // ---- encoding ----
    static bool componentElem(String* n)
        {
        return n.equals(String.withCString("activity")) || n.equals(String.withCString("activity-alias"))
            || n.equals(String.withCString("service")) || n.equals(String.withCString("receiver"))
            || n.equals(String.withCString("provider"));
        }

    // A class name as aapt2 writes it: `.Foo` and `Foo` are the package's.
    static String* className(String* v, String* pkg)
        {
        if (v.byteLength() > (u32)0 && v.byteAt((u32)0) == (u8)'.')
            { String* s = String.withString(pkg); s.append(v); return s; }
        if (v.byteIndexOf(String.withCString(".")) == String.notFound())
            { String* s = String.withString(pkg); s.appendCString("."); s.append(v); return s; }
        return v;
        }

    static String* where(String* file, u32 line)
        {
        return String.withFormat("%s:%u: ", file.cString(), line);
        }

    // Type and data for one attribute, as aapt2 chooses from its formats:
    // a boolean, an enum symbol or flags, an integer, else a string. 0, or
    // the error.
    static String* encodeValue(ApkFragAttr* a, ApkAttrInfo* info)
        {
        String* v = a.value;
        a.isStr = false;
        if (v.byteLength() > (u32)0 && (v.byteAt((u32)0) == (u8)'@' || v.byteAt((u32)0) == (u8)'?'))
            return String.withFormat("%s=\"%s\" names a resource, and an APK xcc writes has none",
                                     a.qname.cString(), v.cString());
        if (info.takes("boolean") && (v.equals(String.withCString("true")) || v.equals(String.withCString("false"))))
            { a.ty = (u32)$12; a.data = v.equals(String.withCString("true")) ? (u32)$FFFFFFFF : (u32)0; return (String*)0; }
        bool isEnum = info.takes("enum");
        bool isFlags = info.takes("flags");
        if (isEnum || isFlags)
            {
            Array* parts = v.splitOnByte((u8)'|');
            u32 bits = (u32)0;
            bool all = parts.count() > (u32)0 && (isFlags || parts.count() == (u32)1);
            for (u32 i = (u32)0; all && i < parts.count(); i = i + (u32)1)
                {
                Object* sv = info.syms.get((Hashable*)((String*)parts.get(i)).trimmed());
                if (sv == (Object*)0) all = false;
                else bits = bits | ((Number*)sv).asU32();
                }
            if (all) { a.ty = isFlags ? (u32)$11 : (u32)$10; a.data = bits; return (String*)0; }
            }
        if (info.takes("integer"))
            {
            bool neg = v.hasPrefix(String.withCString("-"));
            String* body = neg ? v.substringFromByte((u32)1) : v;
            bool hex = body.hasPrefix(String.withCString("0x")) || body.hasPrefix(String.withCString("0X"));
            i64 n = ApkFragment.number(hex ? body.substringFromByte((u32)2) : body, hex);
            if (n >= (i64)0 && n <= (i64)$FFFFFFFF && !(neg && hex))
                {
                a.ty = hex ? (u32)$11 : (u32)$10;
                a.data = neg ? (u32)0 - (u32)n : (u32)n;
                return (String*)0;
                }
            }
        if (info.takes("string")) { a.isStr = true; a.ty = (u32)$03; return (String*)0; }
        return String.withFormat("%s takes %s, and xcc writes no such value from \"%s\"",
                                 a.qname.cString(), info.formats.cString(), v.cString());
        }

    static String* encodeElem(ApkFragElem* e, String* pkg, Map* table, String* file)
        {
        Array* kept = new Array();
        for (u32 i = (u32)0; i < e.attrs.count(); i = i + (u32)1)
            {
            ApkFragAttr* a = (ApkFragAttr*)e.attrs.get(i);
            if (a.qname.equals(String.withCString("xmlns:android"))
                && a.value.equals(String.withCString("http://schemas.android.com/apk/res/android")))
                continue;
            if (!a.qname.hasPrefix(String.withCString("android:")))
                {
                String* m = ApkFragment.where(file, a.line);
                m.appendFormat("'%s' on <%s>: a manifest fragment takes android: attributes only", a.qname.cString(), e.name.cString());
                return m;
                }
            a.local = a.qname.substringFromByte((u32)8);
            ApkAttrInfo* info = (ApkAttrInfo*)table.get((Hashable*)a.local);
            if (info == (ApkAttrInfo*)0)
                {
                String* m = ApkFragment.where(file, a.line);
                m.appendFormat("%s is not an Android framework attribute", a.qname.cString());
                return m;
                }
            a.id = info.id;
            a.value = a.value.replacing(String.withCString("${package}"), pkg);
            if (ApkFragment.componentElem(e.name)
                && (a.local.equals(String.withCString("name")) || a.local.equals(String.withCString("targetActivity"))))
                a.value = ApkFragment.className(a.value, pkg);
            String* err = ApkFragment.encodeValue(a, info);
            if (err != (String*)0)
                {
                String* m = ApkFragment.where(file, a.line);
                m.append(err);
                return m;
                }
            kept.add((Object*)a);
            }
        // Ascending resource id, as aapt2 writes them.
        for (u32 i = (u32)1; i < kept.count(); i = i + (u32)1)
            for (u32 j = i; j > (u32)0 && ((ApkFragAttr*)kept.get(j - (u32)1)).id > ((ApkFragAttr*)kept.get(j)).id; j = j - (u32)1)
                {
                Object* x = kept.get(j); kept.set(j, kept.get(j - (u32)1)); kept.set(j - (u32)1, x);
                }
        e.attrs = kept;
        for (u32 i = (u32)0; i < e.kids.count(); i = i + (u32)1)
            {
            String* err = ApkFragment.encodeElem((ApkFragElem*)e.kids.get(i), pkg, table, file);
            if (err != (String*)0) return err;
            }
        return (String*)0;
        }

    static String* nameOf(ApkFragElem* e)
        {
        for (u32 i = (u32)0; i < e.attrs.count(); i = i + (u32)1)
            if (((ApkFragAttr*)e.attrs.get(i)).local.equals(String.withCString("name")))
                return ((ApkFragAttr*)e.attrs.get(i)).value;
        return (String*)0;
        }

    // Elements that belong to <manifest>, not <application>.
    static bool manifestLevel(String* n)
        {
        Array* names = String.withCString("manifest application uses-sdk uses-permission uses-permission-sdk-23 "
                                          "uses-feature permission permission-group permission-tree queries "
                                          "instrumentation supports-screens compatible-screens supports-gl-texture "
                                          "uses-configuration").splitOnByte((u8)' ');
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            if (n.equals((String*)names.get(i)))
                return true;
        return false;
        }

    // Every fragment's top-level elements, encoded for package `pkg`: each
    // checked against what xcc writes itself (the NativeActivity and the
    // org.compile_xc.app_lib entry) and against the others. 0, or the error.
    static String* encode(Array* roots, Array* files, String* pkg, Map* table)
        {
        Map* seen = new Map();
        for (u32 i = (u32)0; i < roots.count(); i = i + (u32)1)
            {
            ApkFragElem* e = (ApkFragElem*)roots.get(i);
            String* file = (String*)files.get(i);
            if (ApkFragment.manifestLevel(e.name))
                {
                String* m = ApkFragment.where(file, e.line);
                m.appendFormat("<%s> belongs in <manifest>; a manifest fragment's elements go inside <application>", e.name.cString());
                if (e.name.hasPrefix(String.withCString("uses-permission"))) m.appendCString(" (use --uses-permission)");
                return m;
                }
            String* err = ApkFragment.encodeElem(e, pkg, table, file);
            if (err != (String*)0) return err;
            String* n = ApkFragment.nameOf(e);
            if (n == (String*)0) continue;
            if (((e.name.equals(String.withCString("activity")) || e.name.equals(String.withCString("activity-alias")))
                 && n.equals(String.withCString("android.app.NativeActivity")))
                || (e.name.equals(String.withCString("meta-data")) && n.equals(String.withCString("org.compile_xc.app_lib"))))
                {
                String* m = ApkFragment.where(file, e.line);
                m.appendFormat("<%s android:name=\"%s\"> is written by xcc itself", e.name.cString(), n.cString());
                return m;
                }
            String* key = String.withString(e.name);
            key.appendCString(" ");
            key.append(n);
            if (seen.get((Hashable*)key) != (Object*)0)
                {
                String* m = ApkFragment.where(file, e.line);
                m.appendFormat("<%s android:name=\"%s\"> is declared twice (first at %s)", e.name.cString(), n.cString(),
                               ((String*)seen.get((Hashable*)key)).cString());
                return m;
                }
            seen.set((Hashable*)key, (Object*)String.withFormat("%s:%u", file.cString(), e.line));
            }
        return (String*)0;
        }

    // Each android: attribute the elements use, once, into the manifest's
    // attribute table (names and ids side by side).
    static void collectAttrs(Array* elems, Array* names, Array* ids)
        {
        for (u32 i = (u32)0; i < elems.count(); i = i + (u32)1)
            {
            ApkFragElem* e = (ApkFragElem*)elems.get(i);
            for (u32 k = (u32)0; k < e.attrs.count(); k = k + (u32)1)
                {
                ApkFragAttr* a = (ApkFragAttr*)e.attrs.get(k);
                bool have = false;
                for (u32 j = (u32)0; j < names.count() && !have; j = j + (u32)1)
                    have = ((String*)names.get(j)).equals(a.local);
                if (!have) { names.add((Object*)a.local); ids.add((Object*)Number.withU32(a.id)); }
                }
            ApkFragment.collectAttrs(e.kids, names, ids);
            }
        }

    static void emit(Data* body, ApkPool* p, u32 sNsUri, ApkFragElem* e)
        {
        u32 NONE = (u32)$FFFFFFFF;
        u32 sName = p.intern(e.name);
        Data* a = new Data();
        for (u32 k = (u32)0; k < e.attrs.count(); k = k + (u32)1)
            {
            ApkFragAttr* fa = (ApkFragAttr*)e.attrs.get(k);
            u32 an = p.intern(fa.local);
            if (fa.isStr) { u32 sv = p.intern(fa.value); ApkXml.attr(a, sNsUri, an, sv, fa.ty, sv); }
            else ApkXml.attr(a, sNsUri, an, NONE, fa.ty, fa.data);
            }
        ApkXml.startElem(body, NONE, sName, a, e.attrs.count());
        for (u32 k = (u32)0; k < e.kids.count(); k = k + (u32)1)
            ApkFragment.emit(body, p, sNsUri, (ApkFragElem*)e.kids.get(k));
        ApkXml.endElem(body, NONE, sName);
        }
    }
