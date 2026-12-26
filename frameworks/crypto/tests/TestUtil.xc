// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// TestUtil.xc — what the framework's test programs share: hex, reading the
// vector files (run from frameworks/crypto), and counting checks.
#import "Foundation.xc"
#import "Files.xc"
#import "JSON.xc"
#import "Stdio.xc"

class T
    {
    static u32 _checks;
    static u32 _fails;

    static void check(bool ok, String* what)
        {
        _checks = _checks + 1;
        if (!ok)
            {
            _fails = _fails + 1;
            Stdio.printf("  FAIL %s\n", what.cString());
            }
        }

    static void checkC(bool ok, string what) { T.check(ok, String.withCString(what)); }

    // Print the summary; the exit status for main.
    static i32 done(string name)
        {
        if (_fails == 0)
            Stdio.printf("PASS %s (%u checks)\n", name, _checks);
        else
            Stdio.printf("FAIL %s (%u of %u checks failed)\n", name, _fails, _checks);
        return _fails == 0 ? 0 : 1;
        }

    static u32 _nib(u8 c)
        {
        if (c >= '0' && c <= '9') return (u32)(c - '0');
        if (c >= 'a' && c <= 'f') return (u32)(c - 'a') + 10;
        if (c >= 'A' && c <= 'F') return (u32)(c - 'A') + 10;
        return 0;
        }

    static Data* hex(String* s)
        {
        Data* d = Data.withCapacity(s.byteLength() / 2);
        u8* p = s.cString();
        for (u32 i = 0; i + 1 < s.byteLength(); i = i + 2)
            d.appendByte((u8)((T._nib(p[i]) << 4) | T._nib(p[i + 1])));
        return d;
        }

    static Data* hexC(string s) { return T.hex(String.withCString(s)); }

    static bool same(Data* a, Data* b)
        {
        if (a == (Data*)0 || b == (Data*)0 || a.length() != b.length())
            return false;
        for (u32 i = 0; i < a.length(); i++)
            if (a.byteAt(i) != b.byteAt(i))
                return false;
        return true;
        }

    static bool sameBytes(u8* a, Data* b)
        {
        for (u32 i = 0; i < b.length(); i++)
            if (a[i] != b.byteAt(i))
                return false;
        return true;
        }

    // A JSON file under tests/vectors, or null (after saying why).
    static Object* load(string rel)
        {
        String* path = String.withCString("tests/vectors/");
        path.appendCString(rel);
        Data* d = Files.readData(path);
        if (d == (Data*)0)
            {
            Stdio.printf("  cannot read %s (run from frameworks/crypto)\n", path.cString());
            _fails = _fails + 1;
            return (Object*)0;
            }
        Object* v = (Object*)0;
        try
            {
            v = JSON.parseData(d);
            }
        catch (JSONError e)
            {
            Stdio.printf("  %s: %s\n", path.cString(), e.message().cString());
            _fails = _fails + 1;
            }
        return v;
        }

    static String* str(Map* m, string key) { return (String* ?)m.get(String.withCString(key)); }
    static Data* hexOf(Map* m, string key)
        {
        String* s = T.str(m, key);
        return s != (String*)0 ? T.hex(s) : (Data*)0;
        }
    static i64 num(Map* m, string key)
        {
        Number* n = (Number* ?)m.get(String.withCString(key));
        return n != (Number*)0 ? n.asI64() : (i64)-1;
        }

    // "<label> tcId N" for a failure message.
    static String* label(string what, Map* t)
        {
        String* s = String.withCString(what);
        s.appendFormat(" tcId %lld", T.num(t, "tcId"));
        return s;
        }
    }
