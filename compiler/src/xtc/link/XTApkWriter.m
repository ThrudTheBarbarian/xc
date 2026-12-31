#import "XTApkWriter.h"

// ── little-endian emitters ────────────────────────────────────────────────
static void w8(NSMutableData* d, uint8_t v)
    {
    [d appendBytes:&v length:1];
    }
static void w16(NSMutableData* d, uint16_t v)
    {
    for (int i = 0; i < 2; i++)
        w8(d, (uint8_t)(v >> (8 * i)));
    }
static void w32(NSMutableData* d, uint32_t v)
    {
    for (int i = 0; i < 4; i++)
        w8(d, (uint8_t)(v >> (8 * i)));
    }

// ── binary XML ────────────────────────────────────────────────────────────
//
// Chunk types. Every chunk is {u16 type, u16 headerSize, u32 size}, and the
// size covers the header, so a reader can skip a chunk it does not know.
enum
    {
    RES_XML = 0x0003,
    RES_STRING_POOL = 0x0001,
    RES_XML_RESOURCE_MAP = 0x0180,
    RES_XML_START_NS = 0x0100,
    RES_XML_END_NS = 0x0101,
    RES_XML_START_ELEM = 0x0102,
    RES_XML_END_ELEM = 0x0103
    };
// Res_value dataTypes.
enum
    {
    TYPE_STRING = 0x03,
    TYPE_INT_DEC = 0x10,
    TYPE_INT_HEX = 0x11,
    TYPE_INT_BOOLEAN = 0x12
    };
// <activity android:configChanges> (#1264): orientation 0x80 | screenSize
// 0x400 | screenLayout 0x100 | smallestScreenSize 0x800 | keyboardHidden 0x20
// | uiMode 0x200.
#define kActivityConfigChanges 0xFA0u

#define ANDROID_NS @"http://schemas.android.com/apk/res/android"
#define NO_ENTRY 0xFFFFFFFFu

// The framework attributes this manifest uses, in ASCENDING resource-id order.
// That order is not cosmetic: the resource-map chunk is positional, so pool
// string i must be the name of resource id map[i]. Get it wrong and every
// attribute silently binds to the wrong framework attribute.
static NSArray<NSString*>* attrNames(void)
    {
    return @[ @"label", @"name", @"hasCode", @"exported", @"configChanges", @"value",
              @"minSdkVersion", @"targetSdkVersion", @"extractNativeLibs" ];
    }
static NSArray<NSNumber*>* attrIds(void)
    {
    return @[ @0x01010001, @0x01010003, @0x0101000c, @0x01010010, @0x0101001f, @0x01010024,
              @0x0101020c, @0x01010270, @0x010104ea ];
    }

// The <application> attributes --manifest-attr may set: name, framework
// resource id (from the SDK's android.jar), and whether the value is a
// boolean (otherwise a string). Each takes a plain value; theme and icon,
// which name resources, are not here.
static NSArray<NSArray*>* settableAttrs(void)
    {
    return @[ @[ @"label", @0x01010001, @NO ],
              @[ @"debuggable", @0x0101000f, @YES ],
              @[ @"allowBackup", @0x01010280, @YES ],
              @[ @"hardwareAccelerated", @0x010102d3, @YES ],
              @[ @"largeHeap", @0x0101035a, @YES ],
              @[ @"usesCleartextTraffic", @0x010104ec, @YES ],
              @[ @"resizeableActivity", @0x010104f6, @YES ],
              @[ @"requestLegacyExternalStorage", @0x01010603, @YES ],
              @[ @"enableOnBackInvokedCallback", @0x0101066c, @YES ] ];
    }

static NSArray* settableAttr(NSString* name)
    {
    for (NSArray* a in settableAttrs())
        if ([a[0] isEqualToString:name])
            return a;
    return nil;
    }

// A string pool being built: the attribute names occupy the low indices, and
// everything else is interned behind them in first-use order.
@interface XTApkPool : NSObject
@property(nonatomic) NSMutableArray<NSString*>* strings;
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* index;
- (instancetype)initWithAttrNames:(NSArray<NSString*>*)names;
@end

@implementation XTApkPool
- (instancetype)initWithAttrNames:(NSArray<NSString*>*)names
    {
    if ((self = [super init]))
        {
        _strings = [NSMutableArray array];
        _index = [NSMutableDictionary dictionary];
        for (NSString* a in names)
            [self intern:a];
        }
    return self;
    }
- (uint32_t)intern:(NSString*)s
    {
    NSNumber* have = self.index[s];
    if (have)
        return have.unsignedIntValue;
    uint32_t at = (uint32_t)self.strings.count;
    self.index[s] = @(at);
    [self.strings addObject:s];
    return at;
    }
@end

// UTF-16 pool. Each string is {u16 charCount, chars…, u16 0}; the data area is
// padded to 4 so the next chunk starts aligned.
static NSData* poolChunk(XTApkPool* pool)
    {
    NSMutableData* offsets = [NSMutableData data];
    NSMutableData* body = [NSMutableData data];
    for (NSString* s in pool.strings)
        {
        w32(offsets, (uint32_t)body.length);
        NSUInteger n = s.length; // UTF-16 code units
        w16(body, (uint16_t)n);
        unichar buf[n > 0 ? n : 1];
        [s getCharacters:buf range:NSMakeRange(0, n)];
        for (NSUInteger i = 0; i < n; i++)
            w16(body, buf[i]);
        w16(body, 0);
        }
    while (body.length % 4)
        w8(body, 0);
    uint32_t headerSize = 28;
    uint32_t stringsStart = headerSize + (uint32_t)offsets.length;
    NSMutableData* out = [NSMutableData data];
    w16(out, RES_STRING_POOL);
    w16(out, (uint16_t)headerSize);
    w32(out, (uint32_t)(headerSize + offsets.length + body.length));
    w32(out, (uint32_t)pool.strings.count);
    w32(out, 0); // styleCount
    w32(out, 0); // flags: UTF-16, unsorted
    w32(out, stringsStart);
    w32(out, 0); // stylesStart
    [out appendData:offsets];
    [out appendData:body];
    return out;
    }

// One attribute of a START_ELEM: 20 bytes, ending in a Res_value.
static void writeAttr(NSMutableData* d, uint32_t ns, uint32_t name,
                      uint32_t rawValue, uint8_t type, uint32_t data)
    {
    w32(d, ns);
    w32(d, name);
    w32(d, rawValue);
    w16(d, 8);
    w8(d, 0);
    w8(d, type);
    w32(d, data);
    }

static void writeStartElem(NSMutableData* out, uint32_t nsIdx, uint32_t nameIdx,
                           NSData* attrs, NSUInteger attrCount)
    {
    w16(out, RES_XML_START_ELEM);
    w16(out, 16);
    w32(out, (uint32_t)(36 + attrs.length));
    w32(out, 0);        // lineNumber
    w32(out, NO_ENTRY); // comment
    w32(out, nsIdx);
    w32(out, nameIdx);
    w16(out, 20); // attributeStart
    w16(out, 20); // attributeSize
    w16(out, (uint16_t)attrCount);
    w16(out, 0);
    w16(out, 0);
    w16(out, 0); // id / class / style index
    [out appendData:attrs];
    }

static void writeEndElem(NSMutableData* out, uint32_t nsIdx, uint32_t nameIdx)
    {
    w16(out, RES_XML_END_ELEM);
    w16(out, 16);
    w32(out, 24);
    w32(out, 0);
    w32(out, NO_ENTRY);
    w32(out, nsIdx);
    w32(out, nameIdx);
    }


// ── manifest fragments (#1671) ────────────────────────────────────────────
// `--manifest-fragment <file>`: XML elements that go inside <application> (a
// <provider>, <service>, <receiver>, <meta-data>, another <activity>), so a
// library that needs one can ship it beside its .so. Read by a small XML reader
// (elements, attributes, comments; no text, DTD or CDATA), then each attribute
// is encoded as aapt2 would from the framework's attribute table
// (support/arm64/android-attrs.txt, made from android.jar by
// tools/gen-android-attrs.sh): its resource id, and its value typed by the
// attribute's format. Mirrors ApkFragment in the port, byte for byte.

@implementation XTApkFragAttr
@end
@implementation XTApkFragElem
@end

@interface XTApkAttrInfo : NSObject
@property(nonatomic) uint32_t rid;
@property(nonatomic, copy) NSString* formats;
@property(nonatomic) NSMutableDictionary<NSString*, NSNumber*>* syms;
@end
@implementation XTApkAttrInfo
- (BOOL)takes:(NSString*)f
    {
    return [[self.formats componentsSeparatedByString:@"|"] containsObject:f];
    }
@end

@interface XTApkFragReader : NSObject
{
  @public
    const uint8_t* _t;
    NSUInteger _n;
    NSUInteger _i;
    uint32_t _line;
    NSString* _file;
    NSString* _err;
    NSData* _bytes;
}
@end

static BOOL fragSpace(uint8_t c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r'; }
static BOOL fragNameStart(uint8_t c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == ':'; }
static BOOL fragNameChar(uint8_t c) { return fragNameStart(c) || (c >= '0' && c <= '9') || c == '-' || c == '.'; }

// Decimal or hex digits, or -1 when there are none or another character.
static int64_t fragNumber(NSString* s, BOOL hex)
    {
    const char* p = s.UTF8String;
    size_t len = strlen(p);
    if (len == 0 || len > 10)
        return -1;
    int64_t n = 0;
    for (size_t i = 0; i < len; i++)
        {
        uint8_t c = (uint8_t)p[i];
        int64_t dv = -1;
        if (c >= '0' && c <= '9') dv = c - '0';
        else if (hex && c >= 'a' && c <= 'f') dv = c - 'a' + 10;
        else if (hex && c >= 'A' && c <= 'F') dv = c - 'A' + 10;
        if (dv < 0)
            return -1;
        n = n * (hex ? 16 : 10) + dv;
        }
    return n;
    }

@implementation XTApkFragReader
- (void)fail:(NSString*)m
    {
    if (_err)
        return;
    _err = [NSString stringWithFormat:@"%@:%u: %@", _file, _line, m];
    }
- (BOOL)atEnd { return _i >= _n || _err != nil; }
- (uint8_t)peek:(NSUInteger)k { return _i + k < _n ? _t[_i + k] : 0; }
- (BOOL)looking:(const char*)s
    {
    size_t l = strlen(s);
    return _i + l <= _n && memcmp(_t + _i, s, l) == 0;
    }
- (void)bump
    {
    if (_t[_i] == '\n')
        _line++;
    _i++;
    }
- (void)skipSpace
    {
    while (![self atEnd] && fragSpace([self peek:0]))
        [self bump];
    }
- (NSUInteger)find:(const char*)s from:(NSUInteger)from
    {
    size_t l = strlen(s);
    for (NSUInteger k = from; k + l <= _n; k++)
        if (memcmp(_t + k, s, l) == 0)
            return k;
    return NSNotFound;
    }
- (NSString*)sub:(NSUInteger)at len:(NSUInteger)len
    {
    return [[NSString alloc] initWithBytes:_t + at length:len encoding:NSISOLatin1StringEncoding];
    }
// Spaces, comments and (before the first element) an XML declaration.
- (void)skipMisc:(BOOL)decl
    {
    while (![self atEnd])
        {
        [self skipSpace];
        if ([self looking:"<!--"])
            {
            NSUInteger at = [self find:"-->" from:_i + 4];
            if (at == NSNotFound) { [self fail:@"a comment is not closed"]; return; }
            while (_i < at + 3) [self bump];
            continue;
            }
        if (decl && [self looking:"<?xml"])
            {
            NSUInteger at = [self find:"?>" from:_i];
            if (at == NSNotFound) { [self fail:@"the XML declaration is not closed"]; return; }
            while (_i < at + 2) [self bump];
            decl = NO;
            continue;
            }
        return;
        }
    }
- (nullable NSString*)readName
    {
    NSUInteger s = _i;
    if ([self atEnd] || !fragNameStart([self peek:0])) { [self fail:@"expected a name"]; return nil; }
    while (![self atEnd] && fragNameChar([self peek:0])) [self bump];
    return [self sub:s len:_i - s];
    }
// An attribute value with its entities decoded; ASCII only (the manifest's
// string pool is written as ASCII).
- (nullable NSString*)readValue
    {
    uint8_t q = [self peek:0];
    if (q != '"' && q != '\'') { [self fail:@"an attribute value must be quoted"]; return nil; }
    [self bump];
    NSMutableString* v = [NSMutableString string];
    while (YES)
        {
        if ([self atEnd]) { [self fail:@"an attribute value is not closed"]; return nil; }
        uint8_t c = [self peek:0];
        if (c == q) { [self bump]; return v; }
        if (c == '<') { [self fail:@"'<' in an attribute value"]; return nil; }
        if (c >= 0x80) { [self fail:@"an attribute value must be ASCII"]; return nil; }
        if (c != '&') { [v appendFormat:@"%c", c]; [self bump]; continue; }
        NSUInteger semi = [self find:";" from:_i];
        if (semi == NSNotFound || semi - _i > 10) { [self fail:@"a bare '&' in an attribute value (write &amp;)"]; return nil; }
        NSString* ent = [self sub:_i + 1 len:semi - _i - 1];
        uint32_t code = 0;
        if ([ent isEqualToString:@"amp"]) code = '&';
        else if ([ent isEqualToString:@"lt"]) code = '<';
        else if ([ent isEqualToString:@"gt"]) code = '>';
        else if ([ent isEqualToString:@"quot"]) code = '"';
        else if ([ent isEqualToString:@"apos"]) code = '\'';
        else if (ent.length > 1 && [ent characterAtIndex:0] == '#')
            {
            BOOL hex = [ent characterAtIndex:1] == 'x';
            int64_t n = fragNumber([ent substringFromIndex:hex ? 2 : 1], hex);
            if (n < 1 || n > 127) { [self fail:[NSString stringWithFormat:@"'&%@;' is not an ASCII character", ent]]; return nil; }
            code = (uint32_t)n;
            }
        else { [self fail:[NSString stringWithFormat:@"unknown entity '&%@;'", ent]]; return nil; }
        [v appendFormat:@"%c", (char)code];
        while (_i <= semi) [self bump];
        }
    }
- (nullable XTApkFragElem*)readElement
    {
    uint32_t line = _line;
    [self bump]; // '<'
    XTApkFragElem* e = [XTApkFragElem new];
    e.line = line;
    e.name = [self readName];
    e.attrs = [NSMutableArray array];
    e.kids = [NSMutableArray array];
    if (_err) return nil;
    while (YES)
        {
        BOOL sp = ![self atEnd] && fragSpace([self peek:0]);
        [self skipSpace];
        if ([self atEnd]) { [self fail:[NSString stringWithFormat:@"<%@> is not closed", e.name]]; return nil; }
        if ([self looking:"/>"]) { [self bump]; [self bump]; return e; }
        if ([self peek:0] == '>') { [self bump]; break; }
        if (!sp) { [self fail:[NSString stringWithFormat:@"expected a space between attributes in <%@>", e.name]]; return nil; }
        XTApkFragAttr* a = [XTApkFragAttr new];
        a.line = _line;
        a.qname = [self readName];
        if (_err) return nil;
        [self skipSpace];
        if ([self peek:0] != '=') { [self fail:[NSString stringWithFormat:@"attribute '%@' has no value", a.qname]]; return nil; }
        [self bump];
        [self skipSpace];
        a.value = [self readValue];
        if (_err) return nil;
        for (XTApkFragAttr* k in e.attrs)
            if ([k.qname isEqualToString:a.qname])
                { [self fail:[NSString stringWithFormat:@"<%@> has attribute '%@' twice", e.name, a.qname]]; return nil; }
        [e.attrs addObject:a];
        }
    // Content: elements, spaces and comments, then the end tag.
    while (YES)
        {
        [self skipMisc:NO];
        if ([self atEnd]) { [self fail:[NSString stringWithFormat:@"<%@> is not closed", e.name]]; return nil; }
        if ([self looking:"</"])
            {
            [self bump]; [self bump];
            NSString* n = [self readName];
            if (_err) return nil;
            if (![n isEqualToString:e.name]) { [self fail:[NSString stringWithFormat:@"</%@> closes <%@>", n, e.name]]; return nil; }
            [self skipSpace];
            if ([self peek:0] != '>') { [self fail:[NSString stringWithFormat:@"</%@> is not closed", n]]; return nil; }
            [self bump];
            return e;
            }
        if ([self looking:"<!"] || [self looking:"<?"]) { [self fail:@"a DTD, CDATA section or processing instruction is not taken in a manifest fragment"]; return nil; }
        if ([self peek:0] == '<') { XTApkFragElem* k = [self readElement]; if (!k) return nil; [e.kids addObject:k]; continue; }
        [self fail:[NSString stringWithFormat:@"text in <%@>: a manifest element holds only elements", e.name]];
        return nil;
        }
    }
@end

@implementation XTApkFragment

+ (nullable NSArray<XTApkFragElem*>*)readFragment:(NSString*)text file:(NSString*)file error:(NSString**)err
    {
    XTApkFragReader* r = [XTApkFragReader new];
    r->_bytes = [text dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    r->_t = r->_bytes.bytes;
    r->_n = r->_bytes.length;
    r->_i = 0;
    r->_line = 1;
    r->_file = file;
    NSMutableArray* out = [NSMutableArray array];
    [r skipMisc:YES];
    while (![r atEnd])
        {
        if ([r looking:"<!"] || [r looking:"<?"] || [r looking:"</"] || [r peek:0] != '<')
            { [r fail:@"expected an element"]; break; }
        XTApkFragElem* e = [r readElement];
        if (!e) break;
        [out addObject:e];
        [r skipMisc:NO];
        }
    if (!r->_err && out.count == 0)
        { r->_line = 1; [r fail:@"no elements"]; }
    *err = r->_err;
    return r->_err ? nil : out;
    }

+ (NSDictionary*)attrTable:(NSString*)text
    {
    NSMutableDictionary* m = [NSMutableDictionary dictionary];
    for (NSString* l in [text componentsSeparatedByString:@"\n"])
        {
        if (l.length == 0 || [l characterAtIndex:0] == '#') continue;
        NSArray<NSString*>* w = [l componentsSeparatedByString:@" "];
        if (w.count < 3) continue;
        XTApkAttrInfo* info = [XTApkAttrInfo new];
        info.rid = (uint32_t)fragNumber([w[1] substringFromIndex:2], YES);
        info.formats = w[2];
        info.syms = [NSMutableDictionary dictionary];
        for (NSUInteger k = 3; k < w.count; k++)
            {
            NSRange eq = [w[k] rangeOfString:@"="];
            if (eq.location == NSNotFound) continue;
            info.syms[[w[k] substringToIndex:eq.location]] = @((uint32_t)fragNumber([w[k] substringFromIndex:eq.location + 3], YES));
            }
        m[w[0]] = info;
        }
    return m;
    }

static BOOL fragComponentElem(NSString* n)
    {
    return [@[ @"activity", @"activity-alias", @"service", @"receiver", @"provider" ] containsObject:n];
    }

// A class name as aapt2 writes it: `.Foo` and `Foo` are the package's.
static NSString* fragClassName(NSString* v, NSString* pkg)
    {
    if (v.length > 0 && [v characterAtIndex:0] == '.')
        return [pkg stringByAppendingString:v];
    if ([v rangeOfString:@"."].location == NSNotFound)
        return [NSString stringWithFormat:@"%@.%@", pkg, v];
    return v;
    }

static NSString* fragWhere(NSString* file, uint32_t line)
    {
    return [NSString stringWithFormat:@"%@:%u: ", file, line];
    }

// Type and data for one attribute, as aapt2 chooses from its formats: a
// boolean, an enum symbol or flags, an integer, else a string. nil, or the
// error.
static NSString* fragEncodeValue(XTApkFragAttr* a, XTApkAttrInfo* info)
    {
    NSString* v = a.value;
    a.isStr = NO;
    if (v.length > 0 && ([v characterAtIndex:0] == '@' || [v characterAtIndex:0] == '?'))
        return [NSString stringWithFormat:@"%@=\"%@\" names a resource, and an APK xcc writes has none", a.qname, v];
    if ([info takes:@"boolean"] && ([v isEqualToString:@"true"] || [v isEqualToString:@"false"]))
        { a.ty = TYPE_INT_BOOLEAN; a.data = [v isEqualToString:@"true"] ? 0xFFFFFFFFu : 0; return nil; }
    BOOL isEnum = [info takes:@"enum"];
    BOOL isFlags = [info takes:@"flags"];
    if (isEnum || isFlags)
        {
        NSArray<NSString*>* parts = [v componentsSeparatedByString:@"|"];
        uint32_t bits = 0;
        BOOL all = parts.count > 0 && (isFlags || parts.count == 1);
        for (NSUInteger i = 0; all && i < parts.count; i++)
            {
            NSNumber* sv = info.syms[[parts[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
            if (!sv) all = NO;
            else bits |= sv.unsignedIntValue;
            }
        if (all) { a.ty = isFlags ? TYPE_INT_HEX : TYPE_INT_DEC; a.data = bits; return nil; }
        }
    if ([info takes:@"integer"])
        {
        BOOL neg = [v hasPrefix:@"-"];
        NSString* body = neg ? [v substringFromIndex:1] : v;
        BOOL hex = [body hasPrefix:@"0x"] || [body hasPrefix:@"0X"];
        int64_t n = fragNumber(hex ? [body substringFromIndex:2] : body, hex);
        if (n >= 0 && n <= 0xFFFFFFFFll && !(neg && hex))
            {
            a.ty = hex ? TYPE_INT_HEX : TYPE_INT_DEC;
            a.data = neg ? (uint32_t)0 - (uint32_t)n : (uint32_t)n;
            return nil;
            }
        }
    if ([info takes:@"string"]) { a.isStr = YES; a.ty = TYPE_STRING; return nil; }
    return [NSString stringWithFormat:@"%@ takes %@, and xcc writes no such value from \"%@\"", a.qname, info.formats, v];
    }

static NSString* fragEncodeElem(XTApkFragElem* e, NSString* pkg, NSDictionary* table, NSString* file)
    {
    NSMutableArray<XTApkFragAttr*>* kept = [NSMutableArray array];
    for (XTApkFragAttr* a in e.attrs)
        {
        if ([a.qname isEqualToString:@"xmlns:android"] && [a.value isEqualToString:ANDROID_NS])
            continue;
        if (![a.qname hasPrefix:@"android:"])
            return [fragWhere(file, a.line) stringByAppendingFormat:@"'%@' on <%@>: a manifest fragment takes android: attributes only", a.qname, e.name];
        a.local = [a.qname substringFromIndex:8];
        XTApkAttrInfo* info = table[a.local];
        if (!info)
            return [fragWhere(file, a.line) stringByAppendingFormat:@"%@ is not an Android framework attribute", a.qname];
        a.rid = info.rid;
        a.value = [a.value stringByReplacingOccurrencesOfString:@"${package}" withString:pkg];
        if (fragComponentElem(e.name) && ([a.local isEqualToString:@"name"] || [a.local isEqualToString:@"targetActivity"]))
            a.value = fragClassName(a.value, pkg);
        NSString* err = fragEncodeValue(a, info);
        if (err)
            return [fragWhere(file, a.line) stringByAppendingString:err];
        [kept addObject:a];
        }
    // Ascending resource id, as aapt2 writes them (an insertion sort, as the port).
    for (NSUInteger i = 1; i < kept.count; i++)
        for (NSUInteger j = i; j > 0 && kept[j - 1].rid > kept[j].rid; j--)
            [kept exchangeObjectAtIndex:j withObjectAtIndex:j - 1];
    e.attrs = kept;
    for (XTApkFragElem* k in e.kids)
        {
        NSString* err = fragEncodeElem(k, pkg, table, file);
        if (err) return err;
        }
    return nil;
    }

static NSString* fragNameOf(XTApkFragElem* e)
    {
    for (XTApkFragAttr* a in e.attrs)
        if ([a.local isEqualToString:@"name"])
            return a.value;
    return nil;
    }

// Elements that belong to <manifest>, not <application>.
static BOOL fragManifestLevel(NSString* n)
    {
    return [@[ @"manifest", @"application", @"uses-sdk", @"uses-permission", @"uses-permission-sdk-23",
               @"uses-feature", @"permission", @"permission-group", @"permission-tree", @"queries",
               @"instrumentation", @"supports-screens", @"compatible-screens", @"supports-gl-texture",
               @"uses-configuration" ] containsObject:n];
    }

+ (nullable NSString*)encodeFragments:(NSArray<XTApkFragElem*>*)roots
                                files:(NSArray<NSString*>*)files
                              package:(NSString*)pkg
                                table:(NSDictionary*)table
    {
    NSMutableDictionary<NSString*, NSString*>* seen = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < roots.count; i++)
        {
        XTApkFragElem* e = roots[i];
        NSString* file = files[i];
        if (fragManifestLevel(e.name))
            {
            NSString* m = [fragWhere(file, e.line) stringByAppendingFormat:@"<%@> belongs in <manifest>; a manifest fragment's elements go inside <application>", e.name];
            if ([e.name hasPrefix:@"uses-permission"]) m = [m stringByAppendingString:@" (use --uses-permission)"];
            return m;
            }
        NSString* err = fragEncodeElem(e, pkg, table, file);
        if (err) return err;
        NSString* n = fragNameOf(e);
        if (!n) continue;
        if ((([e.name isEqualToString:@"activity"] || [e.name isEqualToString:@"activity-alias"])
             && [n isEqualToString:@"android.app.NativeActivity"])
            || ([e.name isEqualToString:@"meta-data"] && [n isEqualToString:@"org.compile_xc.app_lib"]))
            return [fragWhere(file, e.line) stringByAppendingFormat:@"<%@ android:name=\"%@\"> is written by xcc itself", e.name, n];
        NSString* key = [NSString stringWithFormat:@"%@ %@", e.name, n];
        if (seen[key])
            return [fragWhere(file, e.line) stringByAppendingFormat:@"<%@ android:name=\"%@\"> is declared twice (first at %@)", e.name, n, seen[key]];
        seen[key] = [NSString stringWithFormat:@"%@:%u", file, e.line];
        }
    return nil;
    }
@end

// Each android: attribute the elements use, once, into the manifest's
// attribute table (name, id pairs).
static void fragCollectAttrs(NSArray<XTApkFragElem*>* elems, NSMutableArray<NSArray*>* table)
    {
    for (XTApkFragElem* e in elems)
        {
        for (XTApkFragAttr* a in e.attrs)
            {
            BOOL have = NO;
            for (NSArray* t in table)
                if ([t[0] isEqualToString:a.local]) have = YES;
            if (!have) [table addObject:@[ a.local, @(a.rid) ]];
            }
        fragCollectAttrs(e.kids, table);
        }
    }

static void fragEmit(NSMutableData* body, XTApkPool* p, uint32_t sNsUri, XTApkFragElem* e)
    {
    uint32_t sName = [p intern:e.name];
    NSMutableData* a = [NSMutableData data];
    for (XTApkFragAttr* fa in e.attrs)
        {
        uint32_t an = [p intern:fa.local];
        if (fa.isStr) { uint32_t sv = [p intern:fa.value]; writeAttr(a, sNsUri, an, sv, (uint8_t)fa.ty, sv); }
        else writeAttr(a, sNsUri, an, NO_ENTRY, (uint8_t)fa.ty, fa.data);
        }
    writeStartElem(body, NO_ENTRY, sName, a, e.attrs.count);
    for (XTApkFragElem* k in e.kids)
        fragEmit(body, p, sNsUri, k);
    writeEndElem(body, NO_ENTRY, sName);
    }

@implementation XTApkWriter

+ (uint32_t)crc32:(NSData*)data
    {
    static uint32_t table[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      for (uint32_t i = 0; i < 256; i++)
          {
          uint32_t c = i;
          for (int k = 0; k < 8; k++)
              c = (c & 1) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
          table[i] = c;
          }
    });
    const uint8_t* p = data.bytes;
    uint32_t c = 0xFFFFFFFFu;
    for (NSUInteger i = 0; i < data.length; i++)
        c = table[(c ^ p[i]) & 0xFF] ^ (c >> 8);
    return c ^ 0xFFFFFFFFu;
    }

+ (nullable NSString*)permissionName:(NSString*)name
    {
    if (name.length == 0)
        return nil;
    NSCharacterSet* ok = [NSCharacterSet characterSetWithCharactersInString:
                                             @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_."];
    if ([name rangeOfCharacterFromSet:ok.invertedSet].location != NSNotFound)
        return nil;
    if ([name rangeOfString:@"."].location != NSNotFound)
        return name;
    return [@"android.permission." stringByAppendingString:name];
    }

+ (nullable NSString*)manifestAttrError:(NSString*)spec
    {
    NSRange eq = [spec rangeOfString:@"="];
    if (eq.location == NSNotFound || eq.location == 0)
        return [NSString stringWithFormat:@"--manifest-attr wants name=value, not '%@'", spec];
    NSString* k = [spec substringToIndex:eq.location];
    NSString* v = [spec substringFromIndex:eq.location + 1];
    NSArray* a = settableAttr(k);
    if (!a)
        {
        NSMutableArray<NSString*>* names = [NSMutableArray array];
        for (NSArray* x in settableAttrs())
            [names addObject:x[0]];
        return [NSString stringWithFormat:@"--manifest-attr: <application> has no attribute '%@' it can set; "
                                          @"it takes %@",
                                          k, [names componentsJoinedByString:@", "]];
        }
    if ([a[2] boolValue] && ![v isEqualToString:@"true"] && ![v isEqualToString:@"false"])
        return [NSString stringWithFormat:@"--manifest-attr: %@ takes true or false, not '%@'", k, v];
    return nil;
    }

+ (NSData*)binaryManifestForPackage:(NSString*)pkg
                            libName:(NSString*)libName
                             appLib:(NSString*)appLib
                              label:(NSString*)label
                             minSdk:(int)minSdk
                          targetSdk:(int)targetSdk
                            hasCode:(BOOL)hasCode
                             extras:(NSArray<NSString*>*)extras
                        permissions:(NSArray<NSString*>*)permissions
                          fragments:(NSArray<XTApkFragElem*>*)fragments
                         ipcService:(nullable NSString*)ipcService
                            ipcPeer:(nullable NSString*)ipcPeer
    {
    // --manifest-attr name=value, checked by manifestAttrError: (a later one
    // wins). `label` replaces the default label, on the activity too, which
    // is the name the launcher shows; every other one joins <application>.
    NSMutableDictionary<NSString*, NSString*>* set = [NSMutableDictionary dictionary];
    NSMutableArray<NSString*>* setOrder = [NSMutableArray array];
    for (NSString* e in extras)
        {
        NSRange eq = [e rangeOfString:@"="];
        NSString* k = [e substringToIndex:eq.location];
        if (!set[k])
            [setOrder addObject:k];
        set[k] = [e substringFromIndex:eq.location + 1];
        }
    if (set[@"label"])
        label = set[@"label"];
    // The attribute table: the eight this manifest always uses, and the
    // extras, in ascending resource-id order (the resource map is positional).
    NSMutableArray<NSArray*>* table = [NSMutableArray array];
    for (NSUInteger i = 0; i < attrNames().count; i++)
        [table addObject:@[ attrNames()[i], attrIds()[i] ]];
    NSMutableArray<NSArray*>* appExtras = [NSMutableArray array];
    for (NSString* k in setOrder)
        {
        if ([k isEqualToString:@"label"])
            continue;
        NSArray* a = settableAttr(k);
        [table addObject:@[ a[0], a[1] ]];
        [appExtras addObject:a];
        }
    // --ipc-service: the signature permission and <service> attributes.
    // One APK serving and using its own service: the service runs in its
    // own :ipc process, apart from the activity's main.
    BOOL ipcOwn = ipcService.length && ipcPeer.length && [ipcService isEqualToString:ipcPeer];
    if (ipcService.length)
        {
        [table addObject:@[ @"permission", @0x01010006 ]];
        [table addObject:@[ @"protectionLevel", @0x01010009 ]];
        }
    if (ipcOwn)
        [table addObject:@[ @"process", @0x01010011 ]];
    // …and each attribute a --manifest-fragment element uses (#1671).
    fragCollectAttrs(fragments, table);
    [table sortUsingComparator:^NSComparisonResult(NSArray* x, NSArray* y) {
      return [(NSNumber*)x[1] compare:(NSNumber*)y[1]];
    }];
    NSMutableArray<NSString*>* tableNames = [NSMutableArray array];
    NSMutableArray<NSNumber*>* tableIds = [NSMutableArray array];
    for (NSArray* t in table)
        {
        [tableNames addObject:t[0]];
        [tableIds addObject:t[1]];
        }
    XTApkPool* p = [[XTApkPool alloc] initWithAttrNames:tableNames];
    // Interned up front so the pool reads in a stable order regardless of the
    // order the elements below happen to need them.
    uint32_t sManifest = [p intern:@"manifest"];
    uint32_t sUsesSdk = [p intern:@"uses-sdk"];
    uint32_t sApp = [p intern:@"application"];
    uint32_t sActivity = [p intern:@"activity"];
    uint32_t sMeta = [p intern:@"meta-data"];
    uint32_t sFilter = [p intern:@"intent-filter"];
    uint32_t sAction = [p intern:@"action"];
    uint32_t sCategory = [p intern:@"category"];
    uint32_t sAndroid = [p intern:@"android"];
    uint32_t sNsUri = [p intern:ANDROID_NS];
    uint32_t sPackage = [p intern:@"package"];
    uint32_t sPkg = [p intern:pkg];
    uint32_t sLabel = [p intern:label];
    uint32_t sLib = [p intern:libName];
    uint32_t sNative = [p intern:@"android.app.NativeActivity"];
    uint32_t sLibName = [p intern:@"android.app.lib_name"];
    uint32_t sMain = [p intern:@"android.intent.action.MAIN"];
    uint32_t sLauncher = [p intern:@"android.intent.category.LAUNCHER"];

    NSDictionary<NSString*, NSNumber*>* A = p.index;
    uint32_t aLabel = A[@"label"].unsignedIntValue;
    uint32_t aName = A[@"name"].unsignedIntValue;
    uint32_t aHasCode = A[@"hasCode"].unsignedIntValue;
    uint32_t aExported = A[@"exported"].unsignedIntValue;
    uint32_t aConfigChanges = A[@"configChanges"].unsignedIntValue;
    uint32_t aValue = A[@"value"].unsignedIntValue;
    uint32_t aMinSdk = A[@"minSdkVersion"].unsignedIntValue;
    uint32_t aTgtSdk = A[@"targetSdkVersion"].unsignedIntValue;
    uint32_t aExtract = A[@"extractNativeLibs"].unsignedIntValue;
    // --uses-permission (#1134): interned after everything else, and only when
    // there is one, so a manifest without stays byte for byte as it was. As
    // the port.
    uint32_t sUsesPerm = NO_ENTRY;
    NSMutableArray<NSNumber*>* sPerms = [NSMutableArray array];
    if (permissions.count || ipcPeer.length)
        {
        sUsesPerm = [p intern:@"uses-permission"];
        for (NSString* pn in permissions)
            [sPerms addObject:@([p intern:pn])];
        }
    if (ipcPeer.length)
        [sPerms addObject:@([p intern:[ipcPeer stringByAppendingString:@".XC_IPC"]])];
    // --ipc-service / --ipc-peer: interned only when given, so a manifest
    // without them stays byte for byte as it was.
    uint32_t sIpcPerm = NO_ENTRY, sIpcPermName = NO_ENTRY, sIpcService = NO_ENTRY,
             sIpcLibKey = NO_ENTRY, sQueries = NO_ENTRY, sIpcPkg = NO_ENTRY, sIpcProcess = NO_ENTRY;
    uint32_t aPerm = 0, aProt = 0, aProcess = 0;
    if (ipcService.length)
        {
        sIpcPerm = [p intern:@"permission"];
        sIpcPermName = [p intern:[ipcService stringByAppendingString:@".XC_IPC"]];
        sIpcService = [p intern:@"org.compile_xc.XcIPCService"];
        sIpcLibKey = [p intern:@"org.compile_xc.ipc_lib"];
        aPerm = A[@"permission"].unsignedIntValue;
        aProt = A[@"protectionLevel"].unsignedIntValue;
        if (ipcOwn)
            {
            sIpcProcess = [p intern:@":ipc"];
            aProcess = A[@"process"].unsignedIntValue;
            }
        }
    if (ipcPeer.length)
        {
        sQueries = [p intern:@"queries"];
        sIpcPkg = [p intern:ipcPeer];
        }
    // The app's own library (lib<appLib>.so), always, as
    // <meta-data android:name="org.compile_xc.app_lib"> in <application>
    // (#1229): android.app.lib_name names what NativeActivity loads first
    // (a shim with --lib-name), and since --bundle-id the package's last label
    // need not be the library's name.
    uint32_t sAppLibKey = [p intern:@"org.compile_xc.app_lib"];
    uint32_t sAppLib = [p intern:appLib];

    NSMutableData* body = [NSMutableData data];

    // START_NS android -> the framework URI. Everything namespaced below names
    // the URI by pool index, not the prefix.
    w16(body, RES_XML_START_NS);
    w16(body, 16);
    w32(body, 24);
    w32(body, 0);
    w32(body, NO_ENTRY);
    w32(body, sAndroid);
    // <manifest package="…">
    w32(body, sNsUri);

        {
        NSMutableData* a = [NSMutableData data];
        writeAttr(a, NO_ENTRY, sPackage, sPkg, TYPE_STRING, sPkg);
        writeStartElem(body, NO_ENTRY, sManifest, a, 1);
        // <uses-sdk android:minSdkVersion … targetSdkVersion …/>
        }
        {
        NSMutableData* a = [NSMutableData data];
        writeAttr(a, sNsUri, aMinSdk, NO_ENTRY, TYPE_INT_DEC, (uint32_t)minSdk);
        writeAttr(a, sNsUri, aTgtSdk, NO_ENTRY, TYPE_INT_DEC, (uint32_t)targetSdk);
        writeStartElem(body, NO_ENTRY, sUsesSdk, a, 2);
        writeEndElem(body, NO_ENTRY, sUsesSdk);
        // <uses-permission android:name="..."/>, one per --uses-permission.
        for (NSNumber* sp in sPerms)
            {
            NSMutableData* pa = [NSMutableData data];
            writeAttr(pa, sNsUri, aName, sp.unsignedIntValue, TYPE_STRING, sp.unsignedIntValue);
            writeStartElem(body, NO_ENTRY, sUsesPerm, pa, 1);
            writeEndElem(body, NO_ENTRY, sUsesPerm);
            }
        // --ipc-service: <permission android:name="<pkg>.XC_IPC"
        // android:protectionLevel="signature"/>; --ipc-peer: <queries>.
        if (ipcService.length)
            {
            NSMutableData* pa = [NSMutableData data];
            writeAttr(pa, sNsUri, aName, sIpcPermName, TYPE_STRING, sIpcPermName);
            writeAttr(pa, sNsUri, aProt, NO_ENTRY, TYPE_INT_HEX, 2);   // signature
            writeStartElem(body, NO_ENTRY, sIpcPerm, pa, 2);
            writeEndElem(body, NO_ENTRY, sIpcPerm);
            }
        if (ipcPeer.length)
            {
            writeStartElem(body, NO_ENTRY, sQueries, [NSData data], 0);
            NSMutableData* pa = [NSMutableData data];
            writeAttr(pa, sNsUri, aName, sIpcPkg, TYPE_STRING, sIpcPkg);
            writeStartElem(body, NO_ENTRY, sPackage, pa, 1);
            writeEndElem(body, NO_ENTRY, sPackage);
            writeEndElem(body, NO_ENTRY, sQueries);
            }
        // <application android:label … hasCode=false extractNativeLibs=true>
        }
        {
        NSMutableData* a = [NSMutableData data];
        // Every attribute in ascending resource-id order: label, hasCode,
        // extractNativeLibs and the extras.
        NSMutableArray<NSArray*>* attrs = [NSMutableArray array];
        [attrs addObject:@[ @0x01010001, @(aLabel), @(sLabel), @(TYPE_STRING), @(sLabel) ]];
        [attrs addObject:@[ @0x0101000c, @(aHasCode), @(NO_ENTRY), @(TYPE_INT_BOOLEAN),
                            @(hasCode ? 0xFFFFFFFFu : 0) ]];
        [attrs addObject:@[ @0x010104ea, @(aExtract), @(NO_ENTRY), @(TYPE_INT_BOOLEAN), @0xFFFFFFFFu ]];
        for (NSArray* x in appExtras)
            {
            uint32_t nameIdx = A[x[0]].unsignedIntValue;
            if ([x[2] boolValue])
                [attrs addObject:@[ x[1], @(nameIdx), @(NO_ENTRY), @(TYPE_INT_BOOLEAN),
                                    @([set[x[0]] isEqualToString:@"true"] ? 0xFFFFFFFFu : 0) ]];
            else
                {
                uint32_t sv = [p intern:set[x[0]]];
                [attrs addObject:@[ x[1], @(nameIdx), @(sv), @(TYPE_STRING), @(sv) ]];
                }
            }
        [attrs sortUsingComparator:^NSComparisonResult(NSArray* x, NSArray* y) {
          return [(NSNumber*)x[0] compare:(NSNumber*)y[0]];
        }];
        for (NSArray* x in attrs)
            writeAttr(a, sNsUri, [x[1] unsignedIntValue], [x[2] unsignedIntValue],
                      (uint8_t)[x[3] unsignedIntValue], [x[4] unsignedIntValue]);
        writeStartElem(body, NO_ENTRY, sApp, a, (uint16_t)attrs.count);
        // <meta-data android:name="org.compile_xc.app_lib" android:value=appLib/>
        }
        {
        NSMutableData* a = [NSMutableData data];
        writeAttr(a, sNsUri, aName, sAppLibKey, TYPE_STRING, sAppLibKey);
        writeAttr(a, sNsUri, aValue, sAppLib, TYPE_STRING, sAppLib);
        writeStartElem(body, NO_ENTRY, sMeta, a, 2);
        writeEndElem(body, NO_ENTRY, sMeta);
        // <activity android:label … name=NativeActivity exported=true>
        }
        {
        NSMutableData* a = [NSMutableData data];
        writeAttr(a, sNsUri, aLabel, sLabel, TYPE_STRING, sLabel);
        writeAttr(a, sNsUri, aName, sNative, TYPE_STRING, sNative);
        writeAttr(a, sNsUri, aExported, NO_ENTRY, TYPE_INT_BOOLEAN, 0xFFFFFFFFu);
        // configChanges (#1264): a rotation, a screen-size or layout change, a
        // hardware keyboard and a dark-mode switch reach the running program
        // (onConfigurationChanged) instead of recreating the NativeActivity,
        // which would restart it. orientation|screenSize|screenLayout|
        // smallestScreenSize|keyboardHidden|uiMode, as aapt2 writes it.
        writeAttr(a, sNsUri, aConfigChanges, NO_ENTRY, TYPE_INT_HEX, kActivityConfigChanges);
        writeStartElem(body, NO_ENTRY, sActivity, a, 4);
        // <meta-data android:name="android.app.lib_name" android:value=lib/>
        }
        {
        NSMutableData* a = [NSMutableData data];
        writeAttr(a, sNsUri, aName, sLibName, TYPE_STRING, sLibName);
        writeAttr(a, sNsUri, aValue, sLib, TYPE_STRING, sLib);
        writeStartElem(body, NO_ENTRY, sMeta, a, 2);
        writeEndElem(body, NO_ENTRY, sMeta);
        // <intent-filter><action MAIN/><category LAUNCHER/></intent-filter>
        }
        {
        writeStartElem(body, NO_ENTRY, sFilter, [NSData data], 0);
        NSMutableData* a = [NSMutableData data];
        writeAttr(a, sNsUri, aName, sMain, TYPE_STRING, sMain);
        writeStartElem(body, NO_ENTRY, sAction, a, 1);
        writeEndElem(body, NO_ENTRY, sAction);
        NSMutableData* c = [NSMutableData data];
        writeAttr(c, sNsUri, aName, sLauncher, TYPE_STRING, sLauncher);
        writeStartElem(body, NO_ENTRY, sCategory, c, 1);
        writeEndElem(body, NO_ENTRY, sCategory);
        writeEndElem(body, NO_ENTRY, sFilter);
        }
    writeEndElem(body, NO_ENTRY, sActivity);
    // --ipc-service: <service android:name="org.compile_xc.XcIPCService"
    // android:permission="<pkg>.XC_IPC" android:exported="true"/> and the
    // payload library's name for the Java service to load.
    if (ipcService.length)
        {
        NSMutableData* a = [NSMutableData data];
        writeAttr(a, sNsUri, aName, sIpcService, TYPE_STRING, sIpcService);
        writeAttr(a, sNsUri, aPerm, sIpcPermName, TYPE_STRING, sIpcPermName);
        writeAttr(a, sNsUri, aExported, NO_ENTRY, TYPE_INT_BOOLEAN, 0xFFFFFFFFu);
        if (ipcOwn)
            writeAttr(a, sNsUri, aProcess, sIpcProcess, TYPE_STRING, sIpcProcess);
        uint32_t sSvc = [p intern:@"service"];
        writeStartElem(body, NO_ENTRY, sSvc, a, ipcOwn ? 4 : 3);
        // The library the Java service loads: meta-data inside the <service>,
        // where its getServiceInfo(..., GET_META_DATA) finds it.
        NSMutableData* m = [NSMutableData data];
        writeAttr(m, sNsUri, aName, sIpcLibKey, TYPE_STRING, sIpcLibKey);
        uint32_t sAppLibV = [p intern:appLib];
        writeAttr(m, sNsUri, aValue, sAppLibV, TYPE_STRING, sAppLibV);
        writeStartElem(body, NO_ENTRY, sMeta, m, 2);
        writeEndElem(body, NO_ENTRY, sMeta);
        writeEndElem(body, NO_ENTRY, sSvc);
        }
    // The --manifest-fragment elements, after the activity (#1671).
    for (XTApkFragElem* fe in fragments)
        fragEmit(body, p, sNsUri, fe);
    writeEndElem(body, NO_ENTRY, sApp);
    writeEndElem(body, NO_ENTRY, sManifest);
    w16(body, RES_XML_END_NS);
    w16(body, 16);
    w32(body, 24);
    w32(body, 0);
    w32(body, NO_ENTRY);
    w32(body, sAndroid);
    w32(body, sNsUri);

    // The pool is only final once every string has been interned, so it is
    // built last and prepended.
    NSData* pool = poolChunk(p);
    NSMutableData* map = [NSMutableData data];
    w16(map, RES_XML_RESOURCE_MAP);
    w16(map, 8);
    w32(map, (uint32_t)(8 + tableIds.count * 4));
    for (NSNumber* n in tableIds)
        w32(map, n.unsignedIntValue);

    NSMutableData* out = [NSMutableData data];
    w16(out, RES_XML);
    w16(out, 8);
    w32(out, (uint32_t)(8 + pool.length + map.length + body.length));
    [out appendData:pool];
    [out appendData:map];
    [out appendData:body];
    return out;
    }

+ (NSData*)zipWithEntries:(NSArray<NSDictionary*>*)entries
                alignment:(NSUInteger)alignment
              alignSuffix:(NSString*)alignSuffix
    {
    NSMutableData* out = [NSMutableData data];
    NSMutableData* central = [NSMutableData data];
    NSUInteger count = 0;

    for (NSDictionary* e in entries)
        {
        NSString* name = e[@"name"];
        NSData* data = e[@"data"];
        NSData* nameBytes = [name dataUsingEncoding:NSUTF8StringEncoding];
        uint32_t crc = [self crc32:data];
        NSUInteger localOff = out.length;

        // Pad the EXTRA field so the entry's DATA lands on a boundary. That is
        // what zipalign does after the fact; doing it while writing means the
        // file never has to be rewritten.
        //
        // A library the loader mmaps needs the FULL page alignment; everything
        // else still gets 4, which is what `zipalign -c -p 4` checks and what
        // every other entry was silently missing — our packages have always
        // failed that check on AndroidManifest.xml and classes.dex, since only
        // the suffix match was aligned at all. Nothing refused to install over
        // it, but a gate script that runs zipalign -c reads it as a broken
        // package, and `resources.arsc` (if this writer ever emits one) is a
        // case R+ genuinely refuses — see the note in the header.
        NSUInteger want = (alignSuffix && alignment > 1 && [name hasSuffix:alignSuffix])
                              ? alignment
                              : 4;
        NSUInteger extraLen = 0;
        if (want > 1)
            {
            NSUInteger dataAt = localOff + 30 + nameBytes.length;
            extraLen = (want - (dataAt % want)) % want;
            }

        w32(out, 0x04034b50); // local file header
        w16(out, 20);         // version needed
        w16(out, 0);          // flags
        w16(out, 0);          // method 0 = stored
        w16(out, 0);
        w16(out, 0); // mtime/mdate fixed, so two
                     //   builds of one input give
                     //   the same file
        w32(out, crc);
        w32(out, (uint32_t)data.length);
        w32(out, (uint32_t)data.length);
        w16(out, (uint16_t)nameBytes.length);
        w16(out, (uint16_t)extraLen);
        [out appendData:nameBytes];
        for (NSUInteger i = 0; i < extraLen; i++)
            w8(out, 0);
        [out appendData:data];

        w32(central, 0x02014b50); // central directory entry
        w16(central, 20);
        w16(central, 20);
        w16(central, 0);
        w16(central, 0);
        w16(central, 0);
        w16(central, 0);
        w32(central, crc);
        w32(central, (uint32_t)data.length);
        w32(central, (uint32_t)data.length);
        w16(central, (uint16_t)nameBytes.length);
        w16(central, 0); // extra (central copy)
        w16(central, 0); // comment
        w16(central, 0); // disk
        w16(central, 0); // internal attrs
        w32(central, 0); // external attrs
        w32(central, (uint32_t)localOff);
        [central appendData:nameBytes];
        count++;
        }

    NSUInteger centralOff = out.length;
    [out appendData:central];
    w32(out, 0x06054b50); // end of central directory
    w16(out, 0);
    w16(out, 0);
    w16(out, (uint16_t)count);
    w16(out, (uint16_t)count);
    w32(out, (uint32_t)central.length);
    w32(out, (uint32_t)centralOff);
    w16(out, 0); // comment length
    return out;
    }

@end
