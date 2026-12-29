/* What threads hand over to each other in the right way, and calls that do what they should. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER, a = PTHREAD_MUTEX_INITIALIZER, b = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t c = PTHREAD_MUTEX_INITIALIZER, d = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static pthread_rwlock_t rw = PTHREAD_RWLOCK_INITIALIZER;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int turn, woken, go, data, calls;
static union { long whole; int half; } number;

static void nap(long ms) { struct timespec t = {0, ms * 1000000}; nanosleep(&t, NULL); }
static void next(int n) { __atomic_store_n(&turn, n, __ATOMIC_RELAXED); }
static void await(int n) { while (__atomic_load_n(&turn, __ATOMIC_RELAXED) != n) sched_yield(); }
static void both(pthread_mutex_t *x, pthread_mutex_t *y) {
  pthread_mutex_lock(x); pthread_mutex_lock(y); pthread_mutex_unlock(y); pthread_mutex_unlock(x);
}

static void *waits(void *p) {
  pthread_mutex_lock(&lock);
  pthread_cond_wait(&changed, &lock);
  woken++;
  if (p) both(&b, &a);       /* the main thread took them in the other order before its signal */
  pthread_mutex_unlock(&lock);
  return p;
}

static void *signals(void *p) {
  nap(1);
  pthread_mutex_lock(&lock); go = 1; pthread_cond_signal(&changed); pthread_mutex_unlock(&lock);
  return p;
}

static void *readsToo(void *p) {
  pthread_rwlock_rdlock(&rw);
  pthread_rwlock_unlock(&rw);
  return p;
}

static void prepare(void) { both(&c, &d); nap(5); calls++; }
static void *callsOnce(void *p) { await(1); nap(1); pthread_once(&once, prepare); both(&d, &c); return (void *)(long)calls; }

static void *loadsHalf(void *p) {
  while (__atomic_load_n(&number.half, __ATOMIC_ACQUIRE) == 0) sched_yield();
  return (void *)(long)data;
}

static void *readsPipe(void *p) {
  char x = 0;
  long n = read(*(int *)p, &x, 1);
  next(2);
  return (void *)(n + x);
}

static long clockOf(clockid_t id) { struct timespec t; clock_gettime(id, &t); return t.tv_sec * 1000000000 + t.tv_nsec; }
static int work(int n) { volatile int x = 0; for (int i = 0; i < n; i++) x += i; return x; }
static void *measures(void *p) {
  await(3);
  long before = clockOf(CLOCK_THREAD_CPUTIME_ID);
  work(1000);
  long *spent = p;
  spent[1] = clockOf(CLOCK_THREAD_CPUTIME_ID);
  spent[0] = spent[1] - before;
  return p;
}

int main(void) {
  pthread_t t, u;
  void *x;
  pthread_create(&t, NULL, waits, NULL);
  pthread_create(&u, NULL, waits, NULL);
  nap(5);
  pthread_mutex_lock(&lock); pthread_cond_signal(&changed); pthread_mutex_unlock(&lock);
  nap(5);
  pthread_mutex_lock(&lock); printf("one %d\n", woken); pthread_cond_broadcast(&changed); pthread_mutex_unlock(&lock);
  pthread_join(t, NULL);
  pthread_join(u, NULL);
  printf("all %d\n", woken);

  pthread_create(&t, NULL, waits, &data);
  nap(5);
  both(&a, &b);
  pthread_mutex_lock(&lock); pthread_cond_signal(&changed); pthread_mutex_unlock(&lock);
  pthread_join(t, NULL);

  struct timespec far = {1L << 40, 0};
  pthread_mutex_lock(&lock);
  pthread_create(&t, NULL, signals, NULL);
  int code = 0;
  while (!go && code == 0) code = pthread_cond_timedwait(&changed, &lock, &far);
  pthread_mutex_unlock(&lock);
  pthread_join(t, NULL);
  printf("far %d %d\n", go, code);

  pthread_mutexattr_t kind;
  pthread_mutex_t m;
  pthread_mutexattr_init(&kind);
  pthread_mutexattr_settype(&kind, PTHREAD_MUTEX_ERRORCHECK);
  pthread_mutex_init(&m, &kind);
  printf("not held %d\n", pthread_cond_wait(&changed, &m) == EPERM);

  /* The second reader leaves first and ends while the first one still reads. */
  pthread_rwlock_rdlock(&rw);
  pthread_create(&t, NULL, readsToo, NULL);
  pthread_join(t, NULL);
  printf("readers %d\n", pthread_rwlock_unlock(&rw));

  pthread_create(&t, NULL, callsOnce, NULL);
  next(1);
  pthread_once(&once, prepare);
  pthread_join(t, &x);
  printf("once %ld\n", (long)x);

  pthread_create(&t, NULL, loadsHalf, NULL);
  data = 7;
  __atomic_store_n(&number.whole, 1, __ATOMIC_RELEASE);
  pthread_join(t, &x);
  printf("half %ld\n", (long)x);

  pthread_cond_t *own = malloc(sizeof *own);
  pthread_attr_t *attr = malloc(sizeof *attr);
  size_t guard = 1, size = 1;
  int state = -1;
  printf("made %d", pthread_cond_init(own, NULL));
  printf(" %d %d", pthread_cond_signal(own), pthread_cond_destroy(own));
  pthread_attr_init(attr);
  pthread_attr_getguardsize(attr, &guard);
  pthread_attr_getstacksize(attr, &size);
  pthread_attr_getdetachstate(attr, &state);
  printf(" %zu %d %d\n", guard, size > 0, state == PTHREAD_CREATE_JOINABLE);
  free(own);
  free(attr);

  /* A thread that waits for a file goes on although the main thread never waits. */
  int ends[2];
  if (pipe(ends)) return 1;
  pthread_create(&t, NULL, readsPipe, &ends[0]);
  for (int i = 0; i < 40; i++) sched_yield();
  if (write(ends[1], "a", 1) != 1) return 1;
  await(2);
  pthread_join(t, &x);
  printf("pipe %ld\n", (long)x);

  /* The clocks of the threads add up to that of the process. */
  long spent[2];
  pthread_create(&t, NULL, measures, spent);
  next(3);
  work(3000);
  pthread_join(t, NULL);
  long own1 = clockOf(CLOCK_THREAD_CPUTIME_ID), whole = clockOf(CLOCK_PROCESS_CPUTIME_ID);
  printf("time %d %d %d\n", spent[0] >= 1000 * 20, spent[0] < own1, own1 + spent[1] <= whole);

  const struct timespec *volatile none = NULL;
  printf("nil %d\n", nanosleep(none, NULL));
  printf("detach %d\n", pthread_detach(pthread_self()));
  return 0;
}
