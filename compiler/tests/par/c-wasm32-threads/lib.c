// C used from xc's threads (#1235): thread-locals, errno, the pthread
// identity, and a recursive mutex.
#include <errno.h>
#include <pthread.h>

static _Thread_local int tl_count;
static pthread_mutex_t lock;
static int shared;
static pthread_t ids[3];

void c_init(void)
{
    pthread_mutexattr_t a;
    pthread_mutexattr_init(&a);
    pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&lock, &a);
}

// Counts n into this thread's own counter and sets errno from it.
int c_bump(int n)
{
    for (int i = 0; i < n; i++) tl_count++;
    errno = 100 + tl_count;
    return tl_count;
}

int c_errno(void) { return errno; }

// Adds n to the shared total, holding the recursive mutex twice each time.
void c_add(int slot, int n)
{
    ids[slot] = pthread_self();
    for (int i = 0; i < n; i++) {
        pthread_mutex_lock(&lock);
        pthread_mutex_lock(&lock);
        shared++;
        pthread_mutex_unlock(&lock);
        pthread_mutex_unlock(&lock);
    }
}

int c_shared(void) { return shared; }

// 1 when the three threads that called c_add had three different identities.
int c_distinct(void)
{
    return !pthread_equal(ids[0], ids[1]) && !pthread_equal(ids[0], ids[2]) && !pthread_equal(ids[1], ids[2]);
}
