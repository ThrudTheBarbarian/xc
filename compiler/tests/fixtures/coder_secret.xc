// A secret through a Coder (#1605, part 5). encodeSecret writes a secret Data
// into the archive of a coder that may carry it (Coder.archiveSecretIn): the
// archive is secret storage, its record marked, and decoding gives a secret
// Data back. A plain coder (Coder.archive) refuses it: nothing is archived,
// what was built is wiped, and the call returns null.
//xtc-na: xt6502 — no secret storage there
#import "Stdio.xc"
#import "Coder.xc"
class Sealed : Object <SecureCodable>
    {
    secret: Data* key;
    u32 id;
    void encodeWithCoder(Coder* c)
        {
        c.encodeSecret(key, "key");
        c.encodeU32(id, "id");
        }
    void initWithCoder(Coder* c)
        {
        key = c.decodeSecret("key");
        id = c.decodeU32("id");
        }
    }
i32 main(void)
    {
    Sealed* s = new Sealed();
    u8 raw[4] = { 1, 2, 3, 250 };
    s.key = Data.withBytes(&raw[0], 4);
    s.id = (u32)42;
    Data* plain = Coder.archive((Object*)s, (u8)0);
    Stdio.printf("plain archive: %s\n", plain == (Data*)0 ? "null" : "made");
    Data* sec = Coder.archiveSecretIn((Object*)s, (Object*)0);
    Stdio.printf("secret archive: secret %u, record marked %u\n", Data._isSecret(sec) ? 1 : 0,
                 declassify(sec).stringValue().contains(String.withCString("\"$secret\":true")) ? 1 : 0);
    Set* allowed = new Set();
    allowed.add((Object*)String.withCString("Sealed"));
    try
        {
        Sealed* back = (Sealed* ?)Coder.unarchiveStrict(sec, allowed, (CoderLimits*)0);
        Stdio.printf("decoded: id %u, key secret %u, bytes %u %u\n", back.id, Data._isSecret(back.key) ? 1 : 0,
                     (u32)declassify(back.key.bytes()[0]), (u32)declassify(back.key.bytes()[3]));
        }
    catch (CoderError e)
        {
        Stdio.printf("decode failed: %s\n", e.message().cString());
        }
    return 0;
    }
