// An unsized array parameter, `T name[]`, is a pointer to T, as in C: the
// caller's array arrives as its first element (#1049). The documented entry
// point `i16 main(u8 numArgs, string args[])` is one: its args were a
// zero-size array, so args[0] read as garbage and args[1] crashed. What a
// program is given varies by target (xt6502's loader passes no arguments, a
// GEMDOS program no name), so the arguments are not printed here:
// tests/driver/main-args.sh runs a program with arguments on hosted targets.
#import "Stdio.xc"
void show(u8 n, string a[])
    {
    for (u8 i = 0; i < n; i++)
        Stdio.printf("<%s>\n", a[i]);
    }
u32 total(u32 v[], u32 n)
    {
    u32 s = 0;
    for (u32 i = 0; i < n; i++)
        s = s + v[i];
    return s;
    }
i16 main(u8 numArgs, string args[])
    {
    string xs[3];
    xs[0] = "x";
    xs[1] = "y";
    xs[2] = "z";
    show((u8)3, xs);
    u32 v[4];
    for (u32 i = 0; i < 4; i++)
        v[i] = i * 10 + 1;
    Stdio.printf("total %u\n", total(v, 4));
    return 0;
    }
