// pvnoimp.xc — names libPvLib's private Token (lib-private.sh): refused,
// the error saying Token is private to the library.
#import "Stdio.xc"
#import <PvLib>
i32 main(void)
{
    Token* t = new Token();
    t.init(2);
    Stdio.printf("%u\n", t.value());
    return 0;
}
