// Locks and threads that are used in the wrong way. The argument chooses the case, without one all calls are right.
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
static pthread_rwlock_t rw = PTHREAD_RWLOCK_INITIALIZER;
static pthread_cond_t c = PTHREAD_COND_INITIALIZER;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int opened, calls;

static void first(void) { struct timespec t = {0, 2000000}; nanosleep(&t, NULL); calls++; }
static void *reader(void *p) {
  pthread_once(&once, first);
  pthread_rwlock_rdlock(&rw);
  int r = opened;
  pthread_rwlock_unlock(&rw);
  return (void *)(long)(r + calls);
}
static void *nothing(void *p) { return p; }
static void *waits(void *p) { pthread_rwlock_rdlock(&rw); return p; }

int main(int argc, char **argv) {
  pthread_t t, u;
  switch (argc > 1 ? argv[1][0] : ' ') {
  case 'd': pthread_mutex_lock(&m); pthread_mutex_destroy(&m); break;
  case 'u': pthread_rwlock_unlock(&rw); break;
  case 't': pthread_create(&t, NULL, nothing, NULL); pthread_detach(t); pthread_detach(t); break;
  case 'n': { struct timespec w; w.tv_sec = 1; pthread_mutex_lock(&m); pthread_cond_timedwait(&c, &m, &w); break; }
  case 'w': pthread_rwlock_wrlock(&rw); pthread_create(&t, NULL, waits, NULL); pthread_join(t, NULL); break;
  case 'c': pthread_mutex_lock(&m); pthread_cond_wait(&c, &m); break;
  default: break;
  }
  pthread_rwlock_wrlock(&rw);
  printf("%d %d\n", pthread_rwlock_tryrdlock(&rw) != 0, pthread_rwlock_rdlock(&rw) == EDEADLK);
  pthread_create(&t, NULL, reader, NULL);
  pthread_create(&u, NULL, reader, NULL);
  struct timespec w = {0, 5000000};
  nanosleep(&w, NULL);
  opened = 41;
  pthread_rwlock_unlock(&rw);
  void *x, *y;
  pthread_join(t, &x);
  pthread_join(u, &y);
  printf("%ld %ld\n", (long)x, (long)y);
  struct timespec bad = {0, 2000000000};
  pthread_mutex_lock(&m);
  printf("%d\n", pthread_cond_timedwait(&c, &m, &bad) == EINVAL);
  pthread_mutex_unlock(&m);
  pthread_attr_t a;
  void *stack = malloc(1 << 20), *s;
  size_t n;
  pthread_attr_init(&a);
  printf("%d ", pthread_attr_setstack(&a, stack, 1 << 20));
  pthread_attr_getstack(&a, &s, &n);
  pthread_attr_destroy(&a);
  free(stack);
  printf("%d %zu %d\n", s == stack, n, pthread_equal(pthread_self(), pthread_self()) != 0);
}
