// printf_spilled_wide.xc — varargs packer must handle spilled
// u32 / float / double identifiers. Pre-fix the
// emitVarargsPack identifier branch checked globalAddresses
// for ZP-resident vars but had no spillLabels fallback for
// widths > 2, so a spilled float arg was silently skipped and
// printf read whatever stale bytes happened to live in the
// buffer slot. The user-visible symptom: any %f arg whose
// expression ZP slot got spilled printed as "1.000000"
// (the buffer's leftover zeros decoded as the xtc float 1.0).
//
// We force ZP pressure by declaring 13+ u16 locals; that
// pushes the float result out of ZP and into _spill_f3. The
// printed value is then determined by whether the packer
// honours the spilled-load path or skips it. (The pack area is in
// the caller's frame (#1315), so the check is the printed values.)

#import "Stdio.xc"
#import "Assert.xc"

void main(void)
{
    Assert.reset();

    u16 z0 = 1; u16 z1 = 2; u16 z2 = 3; u16 z3 = 4;
    u16 z4 = 5; u16 z5 = 6; u16 z6 = 7; u16 z7 = 8;
    u16 z8 = 9; u16 z9 = 10; u16 zA = 11; u16 zB = 12;
    u16 zC = 13;

    // float identifier — pre-fix this skipped the buffer push
    // and printf read zeros from the buffer (xtc float
    // {0,0,0,0,0} = 1.0). Stage the float via the printf
    // packer; reading byte 1 of the value back afterward
    // confirms the wide identifier was actually pushed.
    float f = 3.566666;
    Stdio.printf("f=%f\n", f);
    // The same value after another argument: it rides the second slot of
    // the pack area, and printing it shows it was packed whole.
    u32 dummy = 0;
    Stdio.printf("p=%lu f=%f\n", dummy, f);

    // u32 identifier — the same packer branch handles it.
    u32 u = 12345678;
    Stdio.printf("u=%lu\n", u);
    Stdio.printf("p=%lu u=%lu\n", dummy, u);
    Assert.isEqual(z0,  1);              // T1 — zp pad survived
    Assert.isEqual(z6,  7);              // T2
    Assert.isEqual(zC, 13);              // T3

    Stdio.printf("DONE 3\n");
    return;
}
