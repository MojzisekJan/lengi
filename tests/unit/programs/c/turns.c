/* Small programs for --all-orders. The argument chooses one. */
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <linux/futex.h>
#include <sys/syscall.h>
static void wait4(int *p) { syscall(SYS_futex, p, FUTEX_WAIT_PRIVATE, 0, NULL, NULL, 0); }
static void wake4(int *p) { syscall(SYS_futex, p, FUTEX_WAKE_PRIVATE, 1, NULL, NULL, 0); }
#else
static void wait4(int *p) { sched_yield(); }
static void wake4(int *p) { }
#endif

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER, again;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static pthread_rwlock_t rw = PTHREAD_RWLOCK_INITIALIZER;
static int word, order, waiting, over, woken, ends[2];

static void nap(void) { struct timespec t = {0, 1000}; nanosleep(&t, NULL); }
static void *twice(void *p) {
  pthread_mutex_lock(&again); pthread_mutex_lock(&again);
  order = order * 10 + 1;
  pthread_mutex_unlock(&again); pthread_mutex_unlock(&again);
  return p;
}
static void *readsLock(void *p) {
  pthread_rwlock_rdlock(&rw); long seen = order; pthread_rwlock_unlock(&rw);
  return (void *)seen;
}
static void *sleeps(void *p) { nap(); __atomic_store_n(&word, 1, __ATOMIC_SEQ_CST); return p; }
static void *futexWaits(void *p) {
  while (!__atomic_load_n(&word, __ATOMIC_ACQUIRE)) wait4(&word);
  return p;
}
static void *condWaits(void *p) {
  pthread_mutex_lock(&lock);
  waiting++;
  if (!over) pthread_cond_wait(&changed, &lock);
  if (!woken) woken = (int)(long)p;
  pthread_mutex_unlock(&lock);
  return p;
}
static void *readsPipe(void *p) { char x = 0; long n = read(ends[0], &x, 1); return (void *)(n + x); }
static void *locksOnly(void *p) { pthread_mutex_lock(&lock); return p; }
static void *readsOnly(void *p) { pthread_rwlock_rdlock(&rw); return p; }
static void *spins(void *p) { while (!__atomic_load_n(&word, __ATOMIC_ACQUIRE)) sched_yield(); return p; }
static long box[2];
static void *loadsBox(void *p) {
  return (void *)(__atomic_load_n(&word, __ATOMIC_ACQUIRE) ? __atomic_load_n(&box[1], __ATOMIC_RELAXED) : -1);
}
static void *stores(void *p) { __atomic_store_n(&word, 1, __ATOMIC_RELEASE); return p; }

int main(int argc, char **argv) {
  pthread_t t, u;
  void *x = NULL;
  (void)argc;
  switch (argv[1][0]) {
  case 'a': {                      /* a recursive lock */
    pthread_mutexattr_t kind;
    pthread_mutexattr_init(&kind);
    pthread_mutexattr_settype(&kind, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&again, &kind);
    pthread_create(&t, NULL, twice, NULL);
    pthread_mutex_lock(&again); pthread_mutex_lock(&again);
    order = order * 10 + 2;
    pthread_mutex_unlock(&again); pthread_mutex_unlock(&again);
    pthread_join(t, NULL);
    printf("%d\n", order); break; }
  case 'b':                        /* a reader before or after the writer */
    pthread_create(&t, NULL, readsLock, NULL);
    pthread_rwlock_wrlock(&rw); order = 1; pthread_rwlock_unlock(&rw);
    pthread_join(t, &x);
    printf("%ld\n", (long)x); break;
  case 'c':                        /* a sleep can last as long as the others need */
    pthread_create(&t, NULL, sleeps, NULL);
    nap();
    printf("%d\n", __atomic_load_n(&word, __ATOMIC_SEQ_CST));
    pthread_join(t, NULL); break;
  case 'd':                        /* a futex */
    pthread_create(&t, NULL, futexWaits, NULL);
    __atomic_store_n(&word, 1, __ATOMIC_RELEASE); wake4(&word);
    pthread_join(t, NULL);
    printf("done\n"); break;
  case 'e': {                      /* one of two waiting threads is woken, each of them in some order */
    pthread_create(&t, NULL, condWaits, (void *)1L);
    pthread_create(&u, NULL, condWaits, (void *)2L);
    pthread_mutex_lock(&lock); int found = waiting; pthread_cond_signal(&changed); pthread_mutex_unlock(&lock);
    pthread_mutex_lock(&lock); over = 1; pthread_cond_broadcast(&changed); pthread_mutex_unlock(&lock);
    pthread_join(t, NULL); pthread_join(u, NULL);
    printf("%d %d\n", found, woken); break; }
  case 'l':                        /* the end of a thread that nobody joins, before or after that of the program */
    pthread_create(&t, NULL, stores, NULL); break;
  case 'f':                        /* a pipe between threads */
    if (pipe(ends)) return 1;
    pthread_create(&t, NULL, readsPipe, NULL);
    if (write(ends[1], "a", 1) != 1) return 1;
    pthread_join(t, &x);
    printf("%ld\n", (long)x); break;
  case 'g':                        /* the end of the main thread does not wait for a detached one */
    pthread_create(&t, NULL, stores, NULL); pthread_detach(t);
    printf("%d\n", __atomic_load_n(&word, __ATOMIC_ACQUIRE)); break;
  case 'm':                        /* after a plain write nobody sees the atomic values before it */
    pthread_create(&t, NULL, loadsBox, NULL);
    __atomic_store_n(&box[1], 2, __ATOMIC_RELAXED);
    memset(box, 0, sizeof box);
    __atomic_store_n(&word, 1, __ATOMIC_RELEASE);
    __atomic_store_n(&box[1], 5, __ATOMIC_RELAXED);
    pthread_join(t, &x);
    printf("%ld\n", (long)x); break;
  /* No thread can go on. */
  case 'h': pthread_mutex_lock(&lock); pthread_create(&t, NULL, locksOnly, NULL); pthread_join(t, NULL); break;
  case 'i': pthread_rwlock_wrlock(&rw); pthread_create(&t, NULL, readsOnly, NULL); pthread_join(t, NULL); break;
  case 'j': pthread_create(&t, NULL, spins, NULL); pthread_join(t, NULL); break;
  case 'k': pthread_create(&t, NULL, futexWaits, NULL); pthread_join(t, NULL); break;
  }
  return 0;
}
