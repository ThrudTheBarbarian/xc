---
title: Coder
description: "Keyed archiving of an object graph to JSON, optionally gzipped: the xc form of NSKeyedArchiver and NSKeyedUnarchiver in one class."
---

`Coder` writes a graph of objects to JSON and reads it back. It is the xc form
of Foundation's `NSKeyedArchiver` and `NSKeyedUnarchiver`, in one class. The
archive can be gzipped.

```c
#import "Coder.xc"
```

## Overview

To archive, pass the root object to [`archive`](#archive) or
[`archiveJSON`](#archivejson). To restore, pass the result to
[`unarchive`](#unarchive) or [`unarchiveJSON`](#unarchivejson):

```c
Data* blob = Coder.archive(root, 6);         // gzip, level 6
try {
    Point* back = (Point* ?)Coder.unarchive(blob);
    ...
} catch (CoderError e) {
    Stdio.printf("%s\n", e.message().cString());
}
```

Your own classes take part through [`Codable`](/compiler/api/codable/): the
coder calls `encodeWithCoder` on each object while it writes, and
`initWithCoder` on each new instance while it reads. Inside those methods, the
`encode…` and `decode…` methods on this page store and fetch values by string
key. Only keyed coding exists.

An object that appears several times in the graph is written once, and every
reference to it points at that one entry. Shared objects stay shared and a
cycle terminates. Identity is the object's address, so two equal strings that
are separate objects stay separate.

:::note[Availability]
Every target except xt6502, where importing `Coder.xc` is a compile error.
Classes are created by name when an archive is read, which needs the
compiler's class-name support (`className` and `newInstanceOfClass` on
[`Object`](/compiler/api/object/)).
:::

## The format

The archive is a JSON object table in the shape `NSKeyedArchiver` uses:

```json
{"$archiver":"Coder","$version":1,
 "$top":{"root":{"$ref":1}},
 "$objects":["$null",
             {"$class":"Point","x":3,"y":4,"next":{"$ref":2}},
             {"$class":"Point","x":5,"y":6,"next":{"$ref":1}}]}
```

Each object is one entry in `$objects`, and `{"$ref":n}` refers to entry `n`.
Entry 0 is always `"$null"`, so `{"$ref":0}` is a null reference. Scalars
encoded with [`encodeI32`](#encodei32) and the others are written inline in
their object's entry.

The library's value types have a native form:

| Type | Written as |
|------|------------|
| `String` | a JSON string |
| `Number` | a JSON number: `42`, `2.5` |
| `Data` | `{"$class":"Data","$base64":"3q2+7w=="}` |
| `Array` | `{"$class":"Array","$items":[2,3,0]}` (indexes into `$objects`) |
| `Set` | `{"$class":"Set","$items":[4,5]}` |
| `Map` | `{"$class":"Map","$keys":[6,7],"$values":[8,0]}` |

A subclass of one of these is archived as that class.

Numbers are exact. Integers keep all 64 bits. A double is written in the
shortest form that reads back as the same value, and reading rounds correctly,
so a double survives the round trip bit for bit. A `Number` holding a float is
always written with a `.` or an exponent (`3.0`, `1.0e+21`) and an integer
never is, so the kind survives too. JSON has no spelling for NaN or the
infinities: inline they are the strings `"NaN"`, `"Infinity"` and
`"-Infinity"`, and a `Number` holding one is
`{"$class":"Number","$double":"NaN"}`.

Strings are written as UTF-8, with `"`, `\` and the control characters escaped.
A `String` whose bytes are not valid UTF-8 is written as
`{"$class":"String","$base64":…}` so it comes back unchanged.

Keys beginning with `$` are reserved for the format. A key of your own that
begins with `$` is written with a second `$` in front and read back as you
wrote it.

## Compression

With a compression level from 1 to 9, [`archive`](#archive) gzips the finished
JSON once, at that level. [`unarchive`](#unarchive) recognises gzip data by its
first two bytes and inflates it first.

The gzip code is part of `Coder`, so no target needs zlib: an RFC 1951 deflate
(LZ77 over hash chains, fixed and dynamic Huffman blocks) and a full inflate,
in the RFC 1952 wrapper with its CRC-32 and length trailer. `gzip -d` reads the
output, and [`gunzip`](#gunzip) reads what `gzip` writes. Both directions are
public as [`gzip`](#gzip) and [`gunzip`](#gunzip) for data that is not an
archive.

## Errors

[`unarchive`](#unarchive), [`unarchiveJSON`](#unarchivejson) and
[`gunzip`](#gunzip) throw a [`CoderError`](#codererror) when the input is not
JSON, is not a `Coder` archive, names a class the program does not have, fails
its CRC or ends early. The message says which.

Inside `initWithCoder` the `decode…` methods do not throw. A missing key reads
as 0, `false` or null, as in Foundation, so a newer class can read an older
archive; [`containsKey`](#containskey) tells the two apart. A value of the
wrong type or out of range for the method is recorded, and
[`unarchive`](#unarchive) throws it once the graph is finished.

## Untrusted input

[`unarchive`](#unarchive) makes whatever classes an archive names, as long as
the program has them, and runs each one's `init` and `initWithCoder`. That is
right for the program's own files. It is wrong for data from somewhere the
program does not trust: another process, or a file from elsewhere. For that
data, use [`unarchiveStrict`](#unarchivestrict):

```c
Set* allowed = new Set();
allowed.add((Hashable*)String.withCString("Point"));
Point* p = (Point* ?)Coder.unarchiveStrict(data, allowed, nil);
```

- The root may only be one of the classes in `allowed`.
- Inside `initWithCoder`, each object is read with
  [`decodeObjectOfClass`](#decodeobjectofclass), which allows exactly the
  class it names. [`decodeObject`](#decodeobject) is refused.
- The archive can therefore only make classes the program named. A class it
  merely names is refused before anything of it runs, its `init` included.
- The library's value classes (`String`, `Number`, `Data`, `Array`, `Set`,
  `Map`) are always allowed.
- Compressed input is refused.
- [`CoderLimits`](#coderlimits) caps the input's size, its object count, the
  nesting depth and each collection's size.
- Scalars are range-checked against the method that reads them, as they are
  everywhere: `decodeI8` on 300 is an error, not 44.

A class written for such input adopts
[`SecureCodable`](/compiler/api/codable/#securecodable).

## Secrets

An archive is ordinary memory, and an archive written to a file stays on disk,
so a [`secret:`](/compiler/language/crypto/#secret-storage) value is not
archived like other values. A class writes each secret field with
[`encodeSecret`](#encodesecret) and reads it back with
[`decodeSecret`](#decodesecret):

```c
void encodeWithCoder(Coder* c)
{
    c.encodeSecret(key, "key");
}
void initWithCoder(Coder* c)
{
    key = c.decodeSecret("key");
}
```

- Only a coder that may carry secrets takes one:
  [`archiveSecretIn`](#archivesecretin), which IPC uses for its messages. Its
  archive is held in secret storage, wiped when it is freed, and IPC wipes a
  message as soon as it has been sent.
- [`archive`](#archive), [`archiveJSON`](#archivejson) and `archiveIn` refuse a
  secret. Archiving an object that holds one with them archives nothing: what
  was already written is wiped, an error is logged, and the call returns null.
- To keep a secret in a file, encrypt it first and archive the ciphertext.
- Decoding a secret field gives a secret `Data`, whichever decode method reads
  it, and the plain text it was read from is wiped. A `SharedBuffer` written
  with [`encodeSecretBuffer`](#encodesecretbuffer) decodes as a secret
  `SharedBuffer`, in secret storage.
- Giving a secret to any other `encode` method is a `-Wsecret-copy` warning:
  those write their value in the clear.

## Topics

**Archiving** · [archive](#archive) · [archiveJSON](#archivejson) · [archiveSecretIn](#archivesecretin) · [carriesSecrets](#carriessecrets)

**Unarchiving** · [unarchive](#unarchive) · [unarchiveJSON](#unarchivejson) · [unarchiveStrict](#unarchivestrict) · [CoderLimits](#coderlimits)

**Encoding** · [encodeObject](#encodeobject) · [encodeSecret](#encodesecret) · [encodeSecretBuffer](#encodesecretbuffer) · [encodeBool](#encodebool) · [encodeI32](#encodei32) · [encodeU32](#encodeu32) · [encodeI64](#encodei64) · [encodeU64](#encodeu64) · [encodeFloat](#encodefloat) · [encodeDouble](#encodedouble)

**Decoding** · [decodeObject](#decodeobject) · [decodeSecret](#decodesecret) · [decodeObjectOfClass](#decodeobjectofclass) · [decodeObjectOfClasses](#decodeobjectofclasses) · [decodeBool](#decodebool) · [decodeI32](#decodei32) · [decodeU32](#decodeu32) · [decodeI64](#decodei64) · [decodeU64](#decodeu64) · [decodeFloat](#decodefloat) · [decodeDouble](#decodedouble) · [containsKey](#containskey)

**gzip** · [gzip](#gzip) · [gunzip](#gunzip) · [crc32](#crc32)

**Errors** · [CoderError](#codererror)

---

## Archiving

### archive
```c
static Data* archive(Object* root, u8 compression)
```
The archive of `root` and everything it refers to. With `compression` 0 the
result is the UTF-8 JSON text; with 1 to 9 it is that text gzipped at that
level (1 fastest, 9 smallest; above 9 counts as 9).

### archiveJSON
```c
static String* archiveJSON(Object* root)
```
The archive as a JSON [`String`](/compiler/api/string/).

`archive` and `archiveJSON` return null when `root` holds a secret written with
[`encodeSecret`](#encodesecret) (see [Secrets](#secrets)).

### archiveSecretIn
```c
static Data* archiveSecretIn(Object* root, Object* context)
```
The archive of `root` as JSON, by a coder that may carry secrets, with
`context` for the classes that ask for one. An archive holding a secret is
secret storage, wiped when it is freed. For a message to one of the program's
own processes (IPC), which is wiped once sent; not for a file.

### carriesSecrets
```c
bool carriesSecrets(void)
```
Whether this coder takes a secret ([`archiveSecretIn`](#archivesecretin)'s
does).

## Unarchiving

### unarchive
```c
static Object* unarchive(Data* data) throws
```
The root object of an archive made by [`archive`](#archive), compressed or
not. Downcast the result to the class you expect. Throws a
[`CoderError`](#codererror) for anything it cannot read.

### unarchiveJSON
```c
static Object* unarchiveJSON(String* json) throws
```
The same, from JSON text.

### unarchiveStrict
```c
static Object* unarchiveStrict(Data* data, Set* allowed, CoderLimits* limits) throws
```
The root object of an archive from somewhere the program does not trust (see
[Untrusted input](#untrusted-input)). `allowed` holds the names of the classes
the root may be. `limits` may be `nil` for the defaults. Throws a
[`CoderError`](#codererror) for compressed input, for input over a limit, and
for a class not allowed where it appears.

### CoderLimits
```c
class CoderLimits {
    u32 maxBytes;       // 16 MiB
    u32 maxObjects;     // 100 000
    u32 maxDepth;       // 64
    u32 maxElements;    // 1 000 000
}
```
What [`unarchiveStrict`](#unarchivestrict) accepts at most:
- the archive's size in bytes;
- the entries in its object table;
- how deep objects nest inside objects;
- the items in one `Array`, `Set` or `Map`.

`new CoderLimits()` has the defaults shown. The defaults suit a message
between processes; raise them for a large file.

## Encoding

Call these from `encodeWithCoder`. Each writes one value under `key`. Outside
an archive they do nothing.

### encodeObject
```c
void encodeObject(Object* obj, string key)
```
A reference to `obj`, which is archived too the first time it is seen. Null is
allowed.

### encodeSecret
```c
void encodeSecret(secret: Data* d, string key)
```
`d` as a secret: written into secret storage, and marked so that decoding it
gives a secret `Data`. A coder that does not [carry secrets](#carriessecrets)
writes nothing, and its archive returns null (see [Secrets](#secrets)).

### encodeSecretBuffer
```c
void encodeSecretBuffer(secret: Object* o, string key)
```
`o`, a `SharedBuffer`, as a secret: its record is marked so that decoding it
gives a secret `SharedBuffer` in secret storage, and its region travels
beside the message as any other `SharedBuffer`'s does. This is what the code
generated for a `secret: SharedBuffer*` `:ipc` parameter or reply parameter
calls. A coder that does not [carry secrets](#carriessecrets) writes
nothing, and its archive returns null (see [Secrets](#secrets)).

### encodeBool
```c
void encodeBool(bool v, string key)
```

### encodeI32
```c
void encodeI32(i32 v, string key)
```

### encodeU32
```c
void encodeU32(u32 v, string key)
```

### encodeI64
```c
void encodeI64(i64 v, string key)
```

### encodeU64
```c
void encodeU64(u64 v, string key)
```

### encodeFloat
```c
void encodeFloat(f32 v, string key)
```
Written in the shortest form that reads back as the same `f32`.

### encodeDouble
```c
void encodeDouble(f64 v, string key)
```
Written in the shortest form that reads back as the same `f64`.

## Decoding

Call these from `initWithCoder`. A missing key gives 0, `false` or null. A
value of the wrong type, or one that does not fit the method's type, gives the
same and makes [`unarchive`](#unarchive) throw.

### decodeObject
```c
Object* decodeObject(string key)
```
The object stored under `key`. Downcast it: `(Point* ?)coder.decodeObject("next")`.
Inside a cycle this can be an object whose own `initWithCoder` has not finished.
In a [strict decode](#unarchivestrict) it is refused: use
[`decodeObjectOfClass`](#decodeobjectofclass).

### decodeSecret
```c
secret: Data* decodeSecret(string key)
```
The `Data` written under `key` with [`encodeSecret`](#encodesecret), in secret
storage. Allowed in a [strict decode](#unarchivestrict).

### decodeObjectOfClass
```c
Object* decodeObjectOfClass(string key, string className)
```
The object stored under `key`, which must be of class `className` exactly,
else an error. In a [strict decode](#unarchivestrict), naming the class is
what allows it. Works in an ordinary decode too.

### decodeObjectOfClasses
```c
Object* decodeObjectOfClasses(string key, Set* classNames)
```
As [`decodeObjectOfClass`](#decodeobjectofclass), for a value that may be
any of several classes: a base class and the subclasses it accepts, or the
element classes of a collection read here.

### decodeBool
```c
bool decodeBool(string key)
```

### decodeI8, decodeU8, decodeI16, decodeU16
```c
i8 decodeI8(string key)
u8 decodeU8(string key)
i16 decodeI16(string key)
u16 decodeU16(string key)
```
The narrow integers, range-checked. Their `encode…` partners write the same
JSON number as [`encodeI32`](#encodei32).

### decodeI32
```c
i32 decodeI32(string key)
```

### decodeU32
```c
u32 decodeU32(string key)
```

### decodeI64
```c
i64 decodeI64(string key)
```

### decodeU64
```c
u64 decodeU64(string key)
```

### decodeFloat
```c
f32 decodeFloat(string key)
```

### decodeDouble
```c
f64 decodeDouble(string key)
```

### containsKey
```c
bool containsKey(string key)
```
Whether the object being decoded has a value under `key`.

## gzip

### gzip
```c
static Data* gzip(Data* data, u8 level)
```
`data` in gzip format, at `level` 1 to 9. Level 0 stores the bytes
uncompressed inside the gzip wrapper.

### gunzip
```c
static Data* gunzip(Data* data) throws
```
The contents of the first member of a gzip stream. Throws a
[`CoderError`](#codererror) for data that is not gzip, is damaged, fails its
CRC or length check, or ends early.

### crc32
```c
static u32 crc32(u8* p, u32 n)
```
The CRC-32 of `n` bytes, as gzip and zip use it.

## CoderError

```c
class CoderError <Error> {
    String* message(void);
    bool isOverLimit(void);
}
```
What [`unarchive`](#unarchive), [`unarchiveJSON`](#unarchivejson) and
[`gunzip`](#gunzip) throw. It conforms to [`Error`](/compiler/api/error/);
`message` describes the problem, for example
`Coder: unknown class 'Point'` or `gzip: CRC mismatch`. `isOverLimit()` is
true when [`unarchiveStrict`](#unarchivestrict) stopped because the input
broke one of its [`CoderLimits`](#coderlimits), not because it was malformed.

[↑ Topics](#topics)
