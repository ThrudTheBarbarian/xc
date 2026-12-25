#import "Foundation.xc"
#import "IPC.xc"

protocol Bad :version(1.0) :ipc
    {
    void put(secret: u32 pin);
    }

i32 main(void) { return 0; }
