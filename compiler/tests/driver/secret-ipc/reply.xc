#import "Foundation.xc"
#import "IPC.xc"

protocol Bad :version(1.0) :ipc
    {
    void get(u32 id, block reply void(secret: String* s, Error* e));
    }

i32 main(void) { return 0; }
