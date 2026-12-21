// `static optional` is refused as `optional static` is (#1788); it failed with
// an error that named an internal symbol.
// xtc: error "a protocol's static members are its plugin interface and cannot be optional; give the member a version instead"
protocol Fence { static i32 emit(i32 n); static optional i32 maybe(void); }
class Host <Fence> { static i32 emit(i32 n) { return n + 1; } }
i32 main(void) { return Fence.emit(1) - 2; }
