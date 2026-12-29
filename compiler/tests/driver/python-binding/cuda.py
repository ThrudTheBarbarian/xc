# cuda.py DIR CASE — cudalib's module (DIR/cudalib.py) fed tensors in CUDA
# memory by a DLPack producer made with ctypes over the CUDA driver (no
# PyTorch needed). CASE: scale, same, first, copied, measured, device1.
import ctypes, sys
sys.path.insert(0, sys.argv[1])
case = sys.argv[2]

cu = ctypes.WinDLL("nvcuda.dll") if sys.platform == "win32" else ctypes.CDLL("libcuda.so.1")
def ok(rc, what):
    if rc != 0:
        raise SystemExit("cuda.py: %s failed (%d)" % (what, rc))
ok(cu.cuInit(0), "cuInit")
dev = ctypes.c_int()
ok(cu.cuDeviceGet(ctypes.byref(dev), 0), "cuDeviceGet")
ctx = ctypes.c_void_p()
ok(cu.cuDevicePrimaryCtxRetain(ctypes.byref(ctx), dev), "cuDevicePrimaryCtxRetain")
ok(cu.cuCtxSetCurrent(ctx), "cuCtxSetCurrent")
cu.cuMemAlloc_v2.argtypes = [ctypes.POINTER(ctypes.c_uint64), ctypes.c_size_t]
cu.cuMemcpyHtoD_v2.argtypes = [ctypes.c_uint64, ctypes.c_void_p, ctypes.c_size_t]
cu.cuMemcpyDtoH_v2.argtypes = [ctypes.c_void_p, ctypes.c_uint64, ctypes.c_size_t]
cu.cuMemFree_v2.argtypes = [ctypes.c_uint64]

class DLDevice(ctypes.Structure):
    _fields_ = [("device_type", ctypes.c_int32), ("device_id", ctypes.c_int32)]
class DLDataType(ctypes.Structure):
    _fields_ = [("code", ctypes.c_uint8), ("bits", ctypes.c_uint8), ("lanes", ctypes.c_uint16)]
class DLTensor(ctypes.Structure):
    _fields_ = [("data", ctypes.c_void_p), ("device", DLDevice), ("ndim", ctypes.c_int32),
                ("dtype", DLDataType), ("shape", ctypes.POINTER(ctypes.c_int64)),
                ("strides", ctypes.POINTER(ctypes.c_int64)), ("byte_offset", ctypes.c_uint64)]
class DLManaged(ctypes.Structure):
    pass
DELETER = ctypes.CFUNCTYPE(None, ctypes.POINTER(DLManaged))
DLManaged._fields_ = [("dl_tensor", DLTensor), ("manager_ctx", ctypes.c_void_p), ("deleter", DELETER)]
new_capsule = ctypes.PYFUNCTYPE(ctypes.py_object, ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p)(
    ("PyCapsule_New", ctypes.pythonapi))
get_pointer = ctypes.PYFUNCTYPE(ctypes.c_void_p, ctypes.py_object, ctypes.c_char_p)(("PyCapsule_GetPointer", ctypes.pythonapi))

freed = []
@DELETER
def on_delete(m):
    freed.append(1)

class CudaArr:
    """float32 (or uint8) values in CUDA memory, offered through DLPack."""
    def __init__(self, values, ctype=ctypes.c_float, code=2, device_id=0):
        host = (ctype * len(values))(*values)
        self.n = len(values)
        self.ctype = ctype
        self.bytes = ctypes.sizeof(host)
        self.d = ctypes.c_uint64()
        ok(cu.cuMemAlloc_v2(ctypes.byref(self.d), self.bytes), "cuMemAlloc")
        ok(cu.cuMemcpyHtoD_v2(self.d.value, ctypes.addressof(host), self.bytes), "cuMemcpyHtoD")
        self.shape = (ctypes.c_int64 * 1)(len(values))
        self.m = DLManaged()
        t = self.m.dl_tensor
        t.data = self.d.value
        t.device = DLDevice(2, device_id)
        t.ndim = 1
        t.dtype = DLDataType(code, ctypes.sizeof(ctype) * 8, 1)
        t.shape = self.shape
        t.strides = None
        t.byte_offset = 0
        self.m.deleter = on_delete
        self.device_id = device_id
    def __dlpack__(self, stream=None):
        return new_capsule(ctypes.addressof(self.m), b"dltensor", None)
    def __dlpack_device__(self):
        return (2, self.device_id)
    def values(self):
        host = (self.ctype * self.n)()
        ok(cu.cuMemcpyDtoH_v2(ctypes.addressof(host), self.d.value, self.bytes), "cuMemcpyDtoH")
        return list(host)

import cudalib
if case == "scale":
    a = CudaArr([1, 2, 3, 4])
    cudalib.scale(a, 2.5)
    print("scale", a.values(), "freed", len(freed))
elif case == "same":
    a = CudaArr([5, 6, 7])
    r = cudalib.same(a)
    print("same device", r.__dlpack_device__())
    cap = r.__dlpack__()
    m = ctypes.cast(get_pointer(cap, b"dltensor"), ctypes.POINTER(DLManaged)).contents
    print("same data is the producer's", m.dl_tensor.data == a.d.value, "freed", len(freed))
    m.deleter(ctypes.pointer(m))
    del r, cap
    print("same after release, freed", len(freed))
elif case == "device1":
    try:
        cudalib.scale(CudaArr([1, 2], device_id=1), 2.0)
        print("device1: no error")
    except RuntimeError as e:
        print("device1:", e, "freed", len(freed))
elif case == "first":
    print(cudalib.first(CudaArr([1, 2, 3, 4])))
elif case == "copied":
    print(cudalib.copied(CudaArr([1, 2, 3, 4])))
elif case == "measured":
    print(cudalib.measured(CudaArr([65, 66, 0, 0], ctypes.c_uint8, code=1)))
sys.stdout.flush()
