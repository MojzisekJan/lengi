// Small programs with atomic variables for tests/unit/torders.nim, which knows every result that C allows.
// An option such as -DBESIDE_SB names the program.
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#define RLX memory_order_relaxed
#define ACQ memory_order_acquire
#define REL memory_order_release
#define AR memory_order_acq_rel
#define SC memory_order_seq_cst
#define ST(place, value, order) atomic_store_explicit(&place, value, order)
#define LD(place, order) atomic_load_explicit(&place, order)
#define THREAD(name, ...) static void *name(void *arg) { __VA_ARGS__; return arg; }
#define SHOW(...) int main(void) { run(); printf(__VA_ARGS__); }

#ifndef W           // the orders of the stores and loads
#define W SC
#endif
#ifndef R
#define R W
#endif

static atomic_int x, y;
static int data, r1 = 9, r2 = 9;
static _Alignas(8) struct { atomic_int x; int mine; } s;     // both in the same 8 bytes

#if defined BESIDE_SB          // `mine` belongs to one thread and has nothing to do with the order
THREAD(a, ST(s.x, 1, SC); r1 = LD(y, SC))
THREAD(b, ST(y, 1, SC); r2 = LD(s.x, SC); s.mine = 1)
#elif defined BESIDE_MP
THREAD(a, ST(s.x, 1, RLX); s.mine = 1; ST(y, 1, RLX))
THREAD(b, r1 = LD(y, RLX); r2 = LD(s.x, RLX))
#elif defined BESIDE_RACE
THREAD(a, ST(s.x, 1, RLX); s.mine = 1)
THREAD(b, r1 = LD(s.x, RLX); s.mine = 2)
#elif defined OVERWRITTEN      // nobody sees the 1 after the plain write
THREAD(a, ST(s.x, 1, RLX); *(int *)&s.x = 2; ST(y, 1, REL))
THREAD(b, r2 = LD(y, ACQ); if (r2) r1 = LD(s.x, RLX))
#elif defined ASSIGN           // a store does not read, so x = 2 and data = 0 can come together
static atomic_int number;
static _Atomic unsigned char small;
THREAD(a, ST(number, 1, RLX); ST(x, 1, REL))
THREAD(b, data = (small = 300); x = 2; r1 = LD(number, RLX))
#undef SHOW
#define SHOW(...) int main(void) { run(); printf("%d%d %d\n", x, r1, data); }
#elif defined ASSIGN_RACE      // `x = 2` does not hand on what the first thread has released
THREAD(a, data = 1; ST(x, 1, REL))
THREAD(b, if (LD(x, RLX) == 1) x = 2)
#define THIRD
THREAD(c, if (LD(x, ACQ) == 2) r1 = data)
#elif defined WEAK_FAILURE     // a failure is a load with sequential consistency, so it cannot see 0 if the other one does
static int old, done;
THREAD(a, ST(y, 1, SC); done = atomic_compare_exchange_weak_explicit(&x, &old, 5, RLX, SC); r1 = old)
THREAD(b, ST(x, 1, SC); r2 = LD(y, SC))
#undef SHOW
#define SHOW(...) int main(void) { run(); printf("%d%d%d\n", done, r1, r2); }
#elif defined FAILURE          // the compare-exchange fails always
THREAD(a, ST(x, 1, SC); r1 = 7; atomic_compare_exchange_strong_explicit(&y, &r1, 8, W, R))
THREAD(b, ST(y, 1, SC); r2 = LD(x, SC))
#elif defined TWO_WIDTHS       // who has seen a store with a wide load sees it with a narrow one
static union { unsigned long all; unsigned half[2]; unsigned char bytes[8]; } u;
THREAD(a, __atomic_store_n(&u.bytes[0], 1, __ATOMIC_RELAXED))
THREAD(b, r1 = __atomic_load_n(&u.half[0], __ATOMIC_RELAXED); r2 = __atomic_load_n(&u.bytes[0], __ATOMIC_RELAXED))
#elif defined HALF             // a release of all bytes and an acquire of a part, and the other way round
static union { unsigned long all; unsigned half[2]; } u;
#ifndef PART
#define PART 1
#endif
#if defined WIDE_LOAD
THREAD(a, data = 1; __atomic_store_n(&u.half[PART], 1, W))
THREAD(b, if (__atomic_load_n(&u.all, R)) r1 = data)
#elif defined THROUGH          // the first load makes the parts, the second one reads the other part
THREAD(a, data = 1; __atomic_store_n(&u.all, 0x100000001, W))
THREAD(b, __atomic_load_n(&u.half[0], RLX); if (__atomic_load_n(&u.half[1], R)) r1 = data)
#elif defined REST             // a plain write of the other half
THREAD(a, data = 1; __atomic_store_n(&u.all, 0x100000001, W); u.half[0] = 7)
THREAD(b, if (__atomic_load_n(&u.half[1], R)) r1 = data)
#elif defined APART            // two halves have nothing to do with each other
THREAD(a, data = 1; __atomic_store_n(&u.half[0], 1, W))
THREAD(b, __atomic_load_n(&u.half[1], R); r1 = data)
#else
THREAD(a, data = 1; __atomic_store_n(&u.all, 0x100000001, W))
THREAD(b, if (__atomic_load_n(&u.half[PART], R)) r1 = data)
#endif
#elif defined SYNC_RELEASE     // __sync_lock_release is a release store and no fence
static int lock = 1;
THREAD(a, __sync_lock_release(&lock); r1 = LD(y, SC))
THREAD(b, ST(y, 1, SC); r2 = __atomic_load_n(&lock, __ATOMIC_SEQ_CST))
#elif defined SYNC_TAKE        // and __sync_lock_test_and_set an exchange that only acquires
static int lock;
THREAD(a, __sync_lock_test_and_set(&lock, 1); r1 = LD(y, SC))
THREAD(b, ST(y, 1, SC); r2 = __atomic_load_n(&lock, __ATOMIC_SEQ_CST))
#elif defined SYNC_LOCK        // together they make a lock
static int lock;
THREAD(a, while (__sync_lock_test_and_set(&lock, 1)); r1 = ++data; __sync_lock_release(&lock))
THREAD(b, while (__sync_lock_test_and_set(&lock, 1)); r2 = ++data; __sync_lock_release(&lock))
#elif defined X86_FENCES       // sfence orders stores and lfence loads, neither a store and a later load
#ifdef BUFFERS
THREAD(a, ST(x, 1, RLX); __builtin_ia32_sfence(); __builtin_ia32_lfence(); r1 = LD(y, RLX))
THREAD(b, ST(y, 1, RLX); __builtin_ia32_sfence(); __builtin_ia32_lfence(); r2 = LD(x, RLX))
#elif defined FULL
THREAD(a, ST(x, 1, RLX); __builtin_ia32_mfence(); r1 = LD(y, RLX))
THREAD(b, ST(y, 1, RLX); __builtin_ia32_mfence(); r2 = LD(x, RLX))
#else
THREAD(a, ST(x, 1, RLX); __builtin_ia32_sfence(); ST(y, 1, RLX))
THREAD(b, r1 = LD(y, RLX); __builtin_ia32_lfence(); r2 = LD(x, RLX))
#endif
#elif defined FIRST_VALUE      // the initial value is no atomic store
THREAD(a, __c11_atomic_init(&x, 3); ST(y, 1, REL))
#ifdef TOO_EARLY
THREAD(b, r1 = LD(x, RLX))
#else
THREAD(b, if (LD(y, ACQ)) r1 = LD(x, RLX))
#endif
#elif defined WRONG_ORDER
THREAD(a, __atomic_store_n(&data, 1, ACQ))
THREAD(b, r1 = __atomic_load_n(&data, REL))
#elif defined MANY             // the first store may still come after the last load
static atomic_int z;
#if defined BUFFERS            // here it may not
THREAD(a, ST(x, 1, SC); for (int i = 0; i < MANY; i++) ST(z, i, SC); r1 = LD(y, SC))
THREAD(b, ST(y, 1, SC); r2 = LD(x, SC))
#elif defined FENCED
THREAD(a, ST(x, 1, RLX); for (int i = 0; i < MANY; i++) atomic_thread_fence(SC); ST(y, 1, RLX))
THREAD(b, r1 = LD(y, RLX); r2 = LD(x, RLX))
#else
THREAD(a, ST(x, 1, SC); for (int i = 0; i < MANY; i++) ST(z, i, SC); ST(y, 1, RLX))
THREAD(b, r1 = LD(y, RLX); r2 = LD(x, SC))
#endif
// the usual small programs
#elif defined BUFFERING
THREAD(a, ST(x, 1, W); r1 = LD(y, R))
THREAD(b, ST(y, 1, W); r2 = LD(x, R))
#elif defined MESSAGE
THREAD(a, ST(x, 1, RLX); ST(y, 1, W))
THREAD(b, r1 = LD(y, R); r2 = LD(x, RLX))
#elif defined LOAD_FIRST       // C allows 11, lengi does not show it
THREAD(a, r1 = LD(x, R); ST(y, 1, W))
THREAD(b, r2 = LD(y, R); ST(x, 1, W))
#elif defined TWO_STORES
THREAD(a, ST(x, 1, W); ST(y, 2, W))
THREAD(b, ST(y, 1, W); ST(x, 2, W))
#undef SHOW
#define SHOW(...) int main(void) { run(); printf("%d%d\n", LD(x, RLX), LD(y, RLX)); }
#elif defined LOAD_TWICE
THREAD(a, ST(x, 1, RLX); ST(x, 2, RLX))
THREAD(b, r1 = LD(x, RLX); r2 = LD(x, RLX))
#elif defined OWN_STORE
THREAD(a, ST(x, 1, RLX); r1 = LD(x, RLX))
THREAD(b, r2 = LD(x, RLX); ST(x, 2, RLX))
#elif defined FENCED_BUFFERING
THREAD(a, ST(x, 1, RLX); atomic_thread_fence(W); r1 = LD(y, RLX))
THREAD(b, ST(y, 1, RLX); atomic_thread_fence(R); r2 = LD(x, RLX))
#elif defined FENCED_DATA
THREAD(a, data = 1; atomic_thread_fence(W); ST(y, 1, RLX))
THREAD(b, r1 = LD(y, RLX); atomic_thread_fence(R); if (r1) r2 = data)
#elif defined UPDATE_BETWEEN   // an update hands on what was released before it
THREAD(a, data = 1; ST(y, 1, REL))
THREAD(b, atomic_fetch_add_explicit(&y, 1, RLX))
#define THIRD
THREAD(c, r1 = LD(y, ACQ); if (r1 == 2) r2 = data)
#elif defined STORE_BETWEEN    // a store does not, since C++20 not even in the same thread
THREAD(a, data = 1; ST(y, 1, REL); ST(y, 2, RLX))
THREAD(b, r1 = LD(y, ACQ); if (r1 == 2) r2 = data)
#elif defined FAILED_ACQUIRES
THREAD(a, data = 1; ST(y, 1, REL))
THREAD(b, r1 = 7; atomic_compare_exchange_strong_explicit(&y, &r1, 8, W, R); if (r1 == 1) r2 = data)
#elif defined ONCE
static pthread_once_t once = PTHREAD_ONCE_INIT;
static void set(void) { data = 5; ST(x, 1, RLX); }
THREAD(a, pthread_once(&once, set); r1 = data + LD(x, RLX))
THREAD(b, pthread_once(&once, set); r2 = data + LD(x, RLX))
#elif defined MUTEX
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
#define NEXT pthread_mutex_lock(&lock); ST(x, LD(x, RLX) + 1, RLX); data++
THREAD(a, NEXT; r1 = data; pthread_mutex_unlock(&lock))
THREAD(b, NEXT; r2 = LD(x, RLX); pthread_mutex_unlock(&lock))
#elif defined READERS          // they do not order each other
static pthread_rwlock_t lock = PTHREAD_RWLOCK_INITIALIZER;
THREAD(a, pthread_rwlock_rdlock(&lock); data++; pthread_rwlock_unlock(&lock))
THREAD(b, pthread_rwlock_rdlock(&lock); data++; pthread_rwlock_unlock(&lock))
#elif defined WIDE_BUFFERING   // the load reads more bytes than the store writes
static union { unsigned long all; unsigned half[2]; } u;
THREAD(a, __atomic_store_n(&u.half[1], 1, __ATOMIC_SEQ_CST); r1 = LD(y, SC))
THREAD(b, ST(y, 1, SC); r2 = __atomic_load_n(&u.all, __ATOMIC_SEQ_CST) != 0)
#elif defined LOADED           // the load of x is remembered until the first store to x
#ifndef MORE
#define MORE 2
#endif
static atomic_int z[MORE];
THREAD(a, ST(x, 1, SC); r1 = LD(y, SC))
THREAD(b, ST(y, 1, SC); r2 = LD(x, SC); for (int i = 0; i < MORE; i++) LD(z[i], SC))
#elif defined BESIDE_UPDATE    // like BESIDE_SB, for a variable that was stored to before
static int old;
THREAD(a, old = atomic_exchange_explicit(&s.x, 1, SC); r1 = LD(y, SC))
THREAD(b, ST(s.x, 2, RLX); ST(y, 1, SC); r2 = LD(s.x, SC); s.mine = 1)
#undef SHOW
#define SHOW(...) int main(void) { run(); printf("%d%d%d\n", old, r1, r2); }
#endif

static void run(void) {
#ifdef WRONG_ORDER             // with one thread
#ifdef LOADS
  b(0);
#else
  a(0);
#endif
#endif
  pthread_t p, q, third;
  pthread_create(&p, 0, a, 0);
  pthread_create(&q, 0, b, 0);
#ifdef THIRD
  pthread_create(&third, 0, c, 0);
  pthread_join(third, 0);
#endif
  pthread_join(p, 0);
  pthread_join(q, 0);
}

SHOW("%d%d\n", r1, r2)
