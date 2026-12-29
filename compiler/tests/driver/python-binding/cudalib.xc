// cudalib.xc — python-binding.sh's CUDA case (#774): tensors in CUDA memory,
// taken without a copy. A par block on that device reads and writes one; a
// tensor given back stays there; and reading one on the CPU, however it is
// read (an element, memcpy, a C function), stops the program with a run-time
// error that names the device.
#import "Par.xc"

pointer memcpy(pointer dst, pointer src, u64 n);
u64 strlen(u8* s);

// Through its elements' pointer: in a library a tensor's element access is
// a method call, which a GPU block cannot make.
extern void scale(tensor<f32, 1> t, f32 k)
    {
    u64 n = t.shape(0);
    f32* p = t.data();
    par :device(gpu)
        {
        for (u64 i in 0..n)
            p[i] = p[i] * k;
        }
    }

extern tensor<f32, 1> same(tensor<f32, 1> t)
    {
    return t;
    }

extern f32 first(tensor<f32, 1> t)
    {
    return t[0];
    }

extern f32 copied(tensor<f32, 1> t)
    {
    f32 b[4];
    memcpy((pointer)&b[0], (pointer)t.data(), (u64)16);
    return b[0];
    }

extern u64 measured(tensor<u8, 1> t)
    {
    return strlen(t.data());
    }
