// c_words_as_names.xc — C's reserved words that xc does not reserve (char,
// const, do, int, long, restrict, short, signed, union, unsigned) are
// ordinary identifiers (#1163): locals, parameters, struct and class fields,
// methods and a function, and a par block's locals.
//xtc-na: xt6502, m68k — par has no threads there
#import "Stdio.xc"
#import "Par.xc"
struct Pair
{
    i32 signed;
    u32 unsigned;
}
class Holder : Object
{
    i32 short;
    i32 union;
    i32 long(i32 char) { return short + union + char; }
}
i32 restrict(i32 int, i32 const) { return int * const; }
u32 sums[8];
i32 main(void)
{
    i32 do = 2;
    i32 char = 3;
    Pair p;
    p.signed = -4;
    p.unsigned = (u32)5;
    Holder* b = new Holder();
    b.short = 10;
    b.union = 20;
    par pb
    {
        for (u32 i in 0..8)
        {
            u32 long = i * (u32)3;
            u32 short = long + (u32)1;
            sums[i] = short;
        }
    }
    Stdio.printf("%d %d %d %u %d %u\n", restrict(do, char), b.long(char), p.signed, p.unsigned, do + char, sums[7]);
    return 0;
}
