# tensors.py DIR — the tensor half of python-binding.sh: DIR/pylib.py's
# tensor functions, fed by a DLPack producer made with ctypes alone (so it
# needs no numpy), and through numpy too where numpy is installed.
import ctypes, sys
sys.path.insert(0, sys.argv[1])
import pylib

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

deleted = []
@DELETER
def on_delete(m):
    deleted.append(1)

class Arr:
    """A float32 (or other) array in a ctypes buffer, offered through DLPack."""
    def __init__(self, values, shape, ctype=ctypes.c_float, code=2, device=1):
        self.buf = (ctype * len(values))(*values)
        self.shape = (ctypes.c_int64 * len(shape))(*shape)
        self.m = DLManaged()
        t = self.m.dl_tensor
        t.data = ctypes.addressof(self.buf)
        t.device = DLDevice(device, 0)
        t.ndim = len(shape)
        t.dtype = DLDataType(code, ctypes.sizeof(ctype) * 8, 1)
        t.shape = self.shape
        t.strides = None
        t.byte_offset = 0
        self.m.deleter = on_delete
        self.device = device
    def __dlpack__(self, stream=None):
        return new_capsule(ctypes.addressof(self.m), b"dltensor", None)
    def __dlpack_device__(self):
        return (self.device, 0)

a = Arr([1, 2, 3, 4, 5, 6], [2, 3])
print("total", pylib.total(a), "deleted", len(deleted))
v = Arr([1, 2, 3], [3])
pylib.scaleBy(v, 2.5)
print("scaleBy", list(v.buf), "(in place)")
try:
    pylib.total(Arr([1, 2, 3, 4, 5, 6], [2, 3], ctypes.c_double))
    print("f64: no error")
except RuntimeError as e:
    print("f64:", e, "deleted", len(deleted))
try:
    pylib.total(Arr([1, 2], [2]))
    print("rank 1: no error")
except RuntimeError as e:
    print("rank 1:", e)
try:
    pylib.total(Arr([1, 2, 3, 4], [2, 2], device=2))
    print("device: no error")
except ValueError as e:
    print("device:", e)
# CUDA managed memory, which the CPU addresses: taken as the CPU's.
print("managed", pylib.total(Arr([1, 2, 3, 4], [2, 2], device=13)))
try:
    pylib.total([1, 2, 3])
    print("list: no error")
except TypeError as e:
    print("list:", e)

# A tensor given back: read through its own capsule, as a consumer would.
r = pylib.ramp(4)
cap = r.__dlpack__()
m = ctypes.cast(get_pointer(cap, b"dltensor"), ctypes.POINTER(DLManaged)).contents
t = m.dl_tensor
vals = ctypes.cast(t.data, ctypes.POINTER(ctypes.c_int32))
print("ramp", [vals[i] for i in range(t.shape[0])], "ndim", t.ndim, "code", t.dtype.code, "bits", t.dtype.bits)
m.deleter(ctypes.pointer(m))
try:
    r.__dlpack__()
except BufferError as e:
    print("again:", e)
del cap

try:
    import numpy
except ImportError:
    numpy = None
if numpy is not None:
    x = numpy.arange(12, dtype=numpy.float32).reshape(3, 4)
    print("numpy total", pylib.total(x))
    y = numpy.ones(4, dtype=numpy.float32)
    pylib.scaleBy(y, 3.0)
    print("numpy scaleBy", y.tolist())
    z = numpy.from_dlpack(pylib.ramp(3))
    print("numpy ramp", z.tolist(), z.dtype)
    print("numpy strided", pylib.total(x[:, ::2]))
