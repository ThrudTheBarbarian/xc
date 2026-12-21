// lglib.xc — a library's public globals (#1635): a zero-initialised scalar,
// an initialised one, an eight-byte one and a class pointer, which a client
// reaches by name through the interface; and a `static` one, which stays the
// library's own.
#import "Stdio.xc"
class Box { i32 v; void init(i32 x) { v = x; } i32 get(void) { return v; } }
u32 gCount;
u32 gSeed = 7;
i64 gBig = (i64)-5;
Box* gBox;
static u32 gHidden = 5;
void setup(void) { gBox = new Box(40); gCount = 1; }
u32 libCount(void) { return gCount; }
u32 libSeed(void) { return gSeed; }
i64 libBig(void) { return gBig; }
u32 hidden(void) { return gHidden; }
