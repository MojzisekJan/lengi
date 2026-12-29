/* Errors with threads and locks. The argument says which one. */
#include <pthread.h>
#include <sched.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static char bytes[24];

static void *nothing(void *p) { return p; }
static void *writeTwo(void *p) { memset(p, 1, 2); return p; }
static void *freeIt(void *p) { free(p); return p; }
static void *makeBlock(void *p) { *(char **)p = malloc(8); return p; }

/* The turns make sure of what comes first, but they order nothing: every access to `turn` is relaxed. */
static int turn, flag;
static char *block;
static pthread_rwlock_t one = PTHREAD_RWLOCK_INITIALIZER, two = PTHREAD_RWLOCK_INITIALIZER;
static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER;
static void next(int n) { __atomic_store_n(&turn, n, __ATOMIC_RELAXED); }
static void await(int n) { while (__atomic_load_n(&turn, __ATOMIC_RELAXED) != n) sched_yield(); }
static void *readsOne(void *p) { bytes[0] = 1; pthread_rwlock_rdlock(&one); pthread_rwlock_unlock(&one); next(1); return p; }
static void *releases(void *p) { bytes[0] = 1; __atomic_store_n(&flag, 1, __ATOMIC_RELEASE); return p; }
static void *acquires(void *p) {
  while (!__atomic_load_n(&flag, __ATOMIC_ACQUIRE)) sched_yield();
  bytes[0] = 2; next(1); return p;
}
static void *writesFirst(void *p) { bytes[0] = 1; next(1); return p; }
static void *writesSecond(void *p) { await(1); bytes[1] = 1; next(2); return p; }
static void *makes(void *p) { __atomic_store_n(&block, malloc(8), __ATOMIC_RELAXED); return p; }
static char *made(void) { char *p; while (!(p = __atomic_load_n(&block, __ATOMIC_RELAXED))) sched_yield(); return p; }
static void *waitsForGate(void *p) { pthread_mutex_lock(&gate); return p; }
static void *readsTwo(void *p) { pthread_rwlock_rdlock(&two); next(1); return p; }

int main(int argc, char **argv) {
  pthread_t t, u;
  pthread_mutex_t *m = malloc(sizeof *m);
  pthread_cond_t *c = malloc(sizeof *c);
  pthread_rwlock_t rw = PTHREAD_RWLOCK_INITIALIZER;
  char *zeros = calloc(1, 24);
  static char *fresh;
  switch (argv[1][0]) {
  case 'a': pthread_mutex_lock(m); break;
  case 'b': pthread_cond_signal(c); break;
  case 'c': pthread_mutex_init(m, NULL); pthread_mutex_destroy(m); pthread_mutex_lock(m); break;
  case 'd': pthread_rwlock_destroy(&rw); pthread_rwlock_rdlock(&rw); break;
  case 'e': pthread_rwlock_wrlock(&rw); pthread_rwlock_destroy(&rw); break;
  case 'f': pthread_rwlock_unlock(&rw); break;
  case 'g': pthread_create(&t, NULL, nothing, NULL); pthread_join(t, NULL); pthread_join(t, NULL); break;
  case 'h': pthread_create(&t, NULL, nothing, NULL); pthread_detach(t); pthread_detach(t); break;
  case 'i': pthread_create(&t, NULL, nothing, NULL); pthread_detach(t); pthread_join(t, NULL); break;
  case 'j': { struct timespec s; s.tv_sec = 1; pthread_mutex_init(m, NULL); pthread_cond_init(c, NULL); pthread_mutex_lock(m);
              pthread_cond_timedwait(c, m, &s); break; }
  /* Two bytes on both sides of a border of 8 bytes. */
  case 'k': pthread_create(&t, NULL, writeTwo, bytes + 7); bytes[8] = 2; pthread_join(t, NULL); break;
  case 'l': pthread_create(&t, NULL, writeTwo, bytes + 7); bytes[7] = 2; pthread_join(t, NULL); break;
  case 'm': pthread_create(&t, NULL, writeTwo, zeros + 22); zeros[23] = 2; pthread_join(t, NULL); break;
  case 'n': zeros[20] = 1; pthread_create(&t, NULL, freeIt, zeros); zeros[20] = 2; pthread_join(t, NULL); break;
  case 'o': pthread_create(&t, NULL, makeBlock, &fresh); while (!__atomic_load_n(&fresh, __ATOMIC_RELAXED)); fresh[0] = 1;
            pthread_join(t, NULL); break;
  /* The reader of one lock does not come before the writer of another one. */
  case 'p': pthread_create(&t, NULL, readsOne, NULL); await(1); pthread_rwlock_wrlock(&two); bytes[0] = 2; break;
  /* The clocks of both threads are equal when they write. Only the write of the first one comes before this one. */
  case 'q': pthread_create(&t, NULL, releases, NULL); pthread_create(&u, NULL, acquires, NULL); await(1);
            while (!__atomic_load_n(&flag, __ATOMIC_ACQUIRE)) sched_yield();
            bytes[0] = 3; break;
  /* An access to other bytes in between hides nothing. */
  case 'r': pthread_create(&t, NULL, writesFirst, NULL); pthread_create(&u, NULL, writesSecond, NULL); await(2); bytes[0] = 3; break;
  case 's': pthread_create(&t, NULL, nothing, NULL); bytes[0] = 1; pthread_create(&u, NULL, writesSecond, NULL); next(1); await(2);
            bytes[0] = 3; bytes[1] = 3; break;
  case 't': pthread_create(&t, NULL, makes, NULL); free(made()); break;
  case 'u': pthread_create(&t, NULL, makes, NULL); made()[0] = 1; break;
  case 'v': pthread_join((pthread_t)5, NULL); break;
  case 'w': pthread_detach((pthread_t)5); break;
  case 'x': pthread_mutex_lock(&gate); pthread_cond_wait(c, &gate); break;
  case 'y': pthread_cond_init(c, NULL); pthread_cond_wait(c, &gate); break;
  /* The main thread waits for a thread that waits for the main thread. */
  case 'z': pthread_mutex_lock(&gate); pthread_create(&t, NULL, waitsForGate, NULL); pthread_join(t, NULL); break;
  /* Nobody writes to the pipe. */
  case 'B': { int ends[2]; if (pipe(ends) == 0) read(ends[0], bytes, 1); break; }
  /* The thread ends with the lock. */
  case 'A': pthread_rwlock_rdlock(&two); pthread_create(&t, NULL, readsTwo, NULL); await(1); pthread_rwlock_unlock(&two);
            pthread_join(t, NULL); break;
  }
  return argc - 2;
}
