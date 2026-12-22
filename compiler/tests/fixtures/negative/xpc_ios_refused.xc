// XPC.xc on iOS is refused when the program is compiled, naming the
// in-process route: iOS has no XPC listeners or services of a program's own.
// xtc: target arm64-ios
// xtc: error "XPC.xc: iOS has no XPC listeners or services for a program's own worker"
#import "Foundation.xc"
#import "XPC.xc"
i32 main(void) { return (i32)0; }
