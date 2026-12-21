/* c2xc --header test: what a library header written for clang's blocks
 * extension looks like, and what each part becomes. No system includes, so
 * the expected output does not move with the SDK. */
#define T_API __attribute__((visibility("default")))
#define T_GLOBAL(type, object) ((type)&(object))
#define T_FOREVER (~0ull)
#define T_LIMIT 64
#define T_MASK (1u << 31)

typedef struct t_queue_s *t_queue_t;
typedef void (^t_block_t)(void);
typedef void (^t_handler_t)(void *_Nullable event, int code);
typedef union { struct t_queue_s *_q; struct t_obj_s *_o; } t_object_t __attribute__((__transparent_union__));
typedef struct { int x; int y; } t_point;

enum { T_FIRST = 1, T_SECOND, T_HIGH = ~1ull };

extern struct t_queue_s _t_main_q;
#define T_MAIN_QUEUE T_GLOBAL(t_queue_t, _t_main_q)

T_API void t_async(t_queue_t _Nonnull queue, t_block_t _Nonnull block);
T_API void t_apply(unsigned long n, t_queue_t queue, void (^ _Nonnull work)(unsigned long i));
T_API void t_on_event(t_object_t object, t_handler_t _Nullable handler);
T_API int t_retain(t_object_t object);
T_API void t_complete(void (^done)(void (^reply)(int)));
T_API void t_move(t_point p);
T_API t_block_t t_make(void);
T_API int t_log(const char *fmt, ...);
T_API unsigned char *t_name(t_queue_t q, double *out);
static inline int t_inline(int a) { return a + 1; }
