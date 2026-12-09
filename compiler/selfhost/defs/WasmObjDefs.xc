// WasmObjDefs.xc — the constants of clang's wasm32 relocatable objects (#1092),
// shared by the reader (WasmObj) and the decoder (WasmObjText).

// Relocation types (the tool conventions' R_WASM_*).
#define WOBJ_R_FUNCTION_INDEX_LEB 0
#define WOBJ_R_TABLE_INDEX_SLEB 1
#define WOBJ_R_TABLE_INDEX_I32 2
#define WOBJ_R_MEMORY_ADDR_LEB 3
#define WOBJ_R_MEMORY_ADDR_SLEB 4
#define WOBJ_R_MEMORY_ADDR_I32 5
#define WOBJ_R_TYPE_INDEX_LEB 6
#define WOBJ_R_GLOBAL_INDEX_LEB 7
#define WOBJ_R_FUNCTION_OFFSET_I32 8
#define WOBJ_R_SECTION_OFFSET_I32 9
#define WOBJ_R_TABLE_NUMBER_LEB 20
#define WOBJ_R_MEMORY_ADDR_TLS_SLEB 21

// Symbol kinds and flags.
#define WOBJ_SYM_FUNCTION 0
#define WOBJ_SYM_DATA 1
#define WOBJ_SYM_GLOBAL 2
#define WOBJ_SYM_SECTION 3
#define WOBJ_SYM_TABLE 5
#define WOBJ_FLAG_WEAK 1
#define WOBJ_FLAG_LOCAL 2
#define WOBJ_FLAG_UNDEFINED 16
#define WOBJ_FLAG_EXPLICIT_NAME 64
#define WOBJ_FLAG_TLS 256
