// A struct of function pointers in C static data (clang compiles the data,
// with table-slot relocations to functions xcc compiles), copied to another
// struct and called through: pointers are 4 bytes in both halves, so the
// fields are where clang put them.
#include <stdio.h>
typedef struct Methods { void *(*xMalloc)(int); void (*xFree)(void*); int (*xSize)(void*); int (*xInit)(void*); void *pAppData; } Methods;
static char pool[256]; static int used;
static void *myMalloc(int n) { void *p = pool + used; used += n; return p; }
static void myFree(void *p) { (void)p; }
static int mySize(void *p) { return (int)((char*)p - pool); }
static int myInit(void *p) { return p == 0 ? 7 : 8; }
static const Methods defaults = { myMalloc, myFree, mySize, myInit, 0 };
static struct Config { int bMemstat; Methods m; } cfg = { 1, { 0, 0, 0, 0, 0 } };
static void setDefault(void) { cfg.m = defaults; }
int main(void) {
  setDefault();
  int r = cfg.m.xInit(cfg.m.pAppData);
  void *a = cfg.m.xMalloc(10); void *b = cfg.m.xMalloc(20);
  r = r * 100 + cfg.m.xSize(b);
  cfg.m.xFree(a);
  printf("r=%d\n", r);
  return r % 251;
}
