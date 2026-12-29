// proto.xc — a by-protocol plugin image (#1860, plugin-abi.md §1): Spice is
// provided (SpiceImpl conforms), Fence is the host's (`bundle requires`).
// `xcc --bundle` records both in the manifest with their versions and method
// signatures, and the image exports the boundary entry points
// (xcplugin1_open/call/close/free). tests/bundle/plugin.sh checks it.
#import "Foundation.xc"
#import "IPC.xc"

bundle requires Fence;

protocol Fence :version(2.1) :ipc
    {
    void emit(Data* bytes, block reply void(i32 used, Error* e));
    }

protocol Spice :version(1.2) :ipc
    {
    void render(SharedBuffer* src, u32 w, u32 h, block reply void(SharedBuffer* out, Error* e));
    void name(block reply void(String* n, Error* e));
    }

class SpiceImpl <Spice>
    {
    void render(SharedBuffer* src, u32 w, u32 h, block reply void(SharedBuffer* out, Error* e))
        {
        reply((SharedBuffer*)0, nil);
        }
    void name(block reply void(String* n, Error* e))
        {
        reply(String.withCString("spice"), nil);
        }
    }
