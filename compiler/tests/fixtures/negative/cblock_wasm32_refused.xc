// cblock on a target with no Blocks runtime is refused when the program is
// compiled, naming the target, rather than failing to link on _Block_release.
// xtc: target wasm32
// xtc: error "cblock: wasm32 has no Blocks runtime"
#import "Foundation.xc"
#import "CBlock.xc"
void run(cblock work void(void));
i32 main(void) { return (i32)0; }
