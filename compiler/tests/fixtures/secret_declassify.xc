// secret_declassify.xc — declassify(e) is e's value, no longer secret, so it
// may be formatted (#1605): a secret, a local it taints, and a call with a
// secret result, each shown through declassify. tests/driver/secret-format.sh
// checks the same values without it are compile-time errors.
#import "Stdio.xc"

secret: u32 mix(secret: u32 a)
    {
    return a ^ (u32)$5a;
    }

i32 main(void)
    {
    secret: u32 key = 9;
    u32 b = key + (u32)1;
    u32 shown = declassify(b) + (u32)1;
    Stdio.printf("shown %lu, mixed %lu, key %lu\n", shown, declassify(mix(b)), declassify(key));
    return 0;
    }
