// A protocol's static member marked `optional` is refused (#1788): the static
// members are the plugin interface, and a version, not `optional`, marks one
// added later. It was accepted with no meaning.
// xtc: error "a protocol's static members are its plugin interface and cannot be optional; give the member a version instead"
protocol Fence { static i32 emit(i32 n); optional static i32 maybe(void); }
class Host <Fence> { static i32 emit(i32 n) { return n + 1; } }
i32 main(void) { return Fence.emit(1) - 2; }
