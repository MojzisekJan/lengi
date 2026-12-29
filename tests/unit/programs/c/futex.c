/* Calls of the futex of Linux. The argument chooses an error. */
#define _GNU_SOURCE
#include <errno.h>
#include <linux/futex.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static int word, turn, data;
static pthread_mutex_t a = PTHREAD_MUTEX_INITIALIZER, b = PTHREAD_MUTEX_INITIALIZER;

static long futex(int *p, int op, int value, struct timespec *t) { return syscall(SYS_futex, p, op, value, t, NULL, -1); }
static long nowOf(clockid_t id) { struct timespec t; clock_gettime(id, &t); return t.tv_sec * 1000000000 + t.tv_nsec; }
static void nap(long ms) { struct timespec t = {0, ms * 1000000}; nanosleep(&t, NULL); }
static void both(pthread_mutex_t *x, pthread_mutex_t *y) {
  pthread_mutex_lock(x); pthread_mutex_lock(y); pthread_mutex_unlock(y); pthread_mutex_unlock(x);
}

static void *waits(void *p) {
  long r = futex(&word, FUTEX_WAIT_PRIVATE, 0, NULL);
  both(&b, &a);        /* the main thread took them in the other order before it woke this one */
  return (void *)r;
}

/* The kernel orders the calls with a futex, programs rely on that. */
static void *writes(void *p) {
  data = 5;
  futex(&word, FUTEX_WAKE_PRIVATE, 1, NULL);
  __atomic_store_n(&turn, 1, __ATOMIC_RELAXED);
  return p;
}

static void timed(const char *what, int op, clockid_t id) {
  struct timespec t = {0, 2000000};
  if (op != FUTEX_WAIT) { long end = nowOf(id) + 2000000; t.tv_sec = end / 1000000000; t.tv_nsec = end % 1000000000; }
  long start = nowOf(CLOCK_MONOTONIC);
  long r = syscall(SYS_futex, &word, op, 0, &t, NULL, FUTEX_BITSET_MATCH_ANY);
  int late = errno == ETIMEDOUT;
  long spent = nowOf(CLOCK_MONOTONIC) - start;
  printf("%s %ld %d %d\n", what, r, late, spent > 1000000 && spent < 100000000);
}

int main(int argc, char **argv) {
  pthread_t t, u;
  if (argc > 1 && argv[1][0] == 'u') { int *p = malloc(4); return futex(p, FUTEX_WAIT, 0, NULL); }
  if (argc > 1) return futex(&word, FUTEX_REQUEUE, 1, NULL);
  timed("relative", FUTEX_WAIT, CLOCK_MONOTONIC);
  timed("monotonic", FUTEX_WAIT_BITSET, CLOCK_MONOTONIC);
  timed("real", FUTEX_WAIT_BITSET | FUTEX_CLOCK_REALTIME, CLOCK_REALTIME);

  pthread_create(&t, NULL, waits, NULL);
  pthread_create(&u, NULL, waits, NULL);
  nap(5);
  both(&a, &b);
  long first = futex(&word, FUTEX_WAKE_PRIVATE, 1, NULL);
  long rest = futex(&word, FUTEX_WAKE_PRIVATE, 100, NULL);
  void *x, *y;
  pthread_join(t, &x);
  pthread_join(u, &y);
  printf("woken %ld %ld %ld %ld\n", first, rest, (long)x, (long)y);

  pthread_create(&t, NULL, writes, NULL);
  while (!__atomic_load_n(&turn, __ATOMIC_RELAXED)) sched_yield();
  futex(&word, FUTEX_WAKE_PRIVATE, 1, NULL);
  printf("data %d\n", data);
  pthread_join(t, NULL);
  return 0;
}
