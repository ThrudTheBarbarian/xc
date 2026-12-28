// base64_rfc6455.xc — Base64 both ways: every tail length with a round
// trip through decode, malformed input refused, and RFC 6455's handshake
// example, base64(sha1(key + GUID)) as the Sec-WebSocket-Accept value, from
// the SHA-1 digest the RFC gives. (SHA-1 itself is in the Crypto framework
// and checked by its tests, frameworks/crypto/tests/test_sha.xc.)
#import "Stdio.xc"
#import "Base64.xc"
i32 main(void)
    {
    // Base64: every tail length, and a round trip through decode
    u8 bytes[6] = {(u8)0xde, (u8)0xad, (u8)0xbe, (u8)0xef, (u8)0x01, (u8)0x02};
    for (u32 n = (u32)0; n <= (u32)6; n++)
        {
        String* e = Base64.encode(bytes, n);
        Data* d = Base64.decode(e);
        bool same = d != 0 && d.length() == n;
        for (u32 i = (u32)0; same && i < n; i++)
            same = d.bytes()[i] == bytes[i];
        Stdio.printf("%u '%s' round trip %d\n", n, e.cString(), (i32)(same ? 1 : 0));
        }
    Stdio.printf("bad: %d %d %d\n", (i32)(Base64.decode(String.withCString("abc")) == 0 ? 1 : 0),
                 (i32)(Base64.decode(String.withCString("ab=c")) == 0 ? 1 : 0),
                 (i32)(Base64.decode(String.withCString("a b=")) == 0 ? 1 : 0));
    // RFC 6455 §1.3: SHA-1 of the key and the GUID, and its Base64 form,
    // the expected accept value
    u8 h[20] = {(u8)0xb3, (u8)0x7a, (u8)0x4f, (u8)0x2c, (u8)0xc0, (u8)0x62, (u8)0x4f, (u8)0x16, (u8)0x90, (u8)0xf6,
                (u8)0x46, (u8)0x06, (u8)0xcf, (u8)0x38, (u8)0x59, (u8)0x45, (u8)0xb2, (u8)0xbe, (u8)0xc4, (u8)0xea};
    Stdio.printf("accept %s\n", Base64.encode(h, (u32)20).cString());
    return (i32)0;
    }
