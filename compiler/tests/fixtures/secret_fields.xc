// secret_fields.xc — `secret:` fields (#1605). A secret array field is wiped
// when its object is freed (the class's dealloc does it, after its
// releases), and an object stored into a secret field moves its bytes into
// secret storage: a Data by a bare ivar store (sealed = d), and one through a
// field typed Object*, which the run-time check finds is a Data. "marks 11"
// is both; the pin reads zero once the Vault is freed. Without `secret:`,
// nothing is marked and all 16 pin bytes are left.
//
//xtc-na: xt6502 — no secret arrays there (its heap is its own allocator)
#import "Stdio.xc"
#import "Data.xc"
class Vault
{
    secret: u8 pin[16];
    secret: Data* sealed;
    secret: Object* any;
    u32 plain;

    void fill(void)
    {
        for (u32 i = 0; i < 16; i++)
            pin[i] = (u8)(0xA0 + i);
        plain = 7;
    }

    void seal(Data* d)
    {
        sealed = d;                         // a bare ivar store: d moves into secret storage
    }
}
u8* gPin;
// The Vault lives in this function: its scope's end frees it.
u32 useVault(void)
{
    u8 src[8];
    for (u32 i = 0; i < 8; i++)
        src[i] = (u8)(0xB0 + i);
    Vault* v = new Vault();
    v.fill();
    gPin = &v.pin[0];
    Data* a = Data.withBytes(&src[0], 8);
    v.seal(a);
    Data* b = Data.withBytes(&src[0], 8);
    v.any = b;                              // through Object*: decided at run time
    return (Data._isSecret(a) ? 10 : 0) + (Data._isSecret(b) ? 1 : 0);
}
i32 main(void)
{
    u32 marks = useVault();
    u32 left = 0;
    for (u32 i = 0; i < 16; i++)
        if (gPin[i] >= 0xA0)
            left++;
    Stdio.printf("marks %u, pin left %u\n", marks, left);
    return 0;
}
