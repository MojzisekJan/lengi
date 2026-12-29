/* Threads and locks that are used in the right way. */
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static char bytes[24];
static int shared, inside;
static pthread_rwlock_t rw = PTHREAD_RWLOCK_INITIALIZER;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static int ready, finished;

/* Each thread has every second byte. */
static void *own(void *p) {
  for (int round = 0; round < 2; round++)
    for (long i = (long)p; i < 24; i += 2) bytes[i]++;
  return p;
}

/* The unlock of a reader comes before the lock of the next writer. */
static void *readers(void *p) {
  for (int i = 0; i < 3; i++) {
    pthread_rwlock_rdlock(&rw); int x = shared; pthread_rwlock_unlock(&rw);
    pthread_rwlock_wrlock(&rw); shared = x >= 0 ? shared + 1 : 0; pthread_rwlock_unlock(&rw);
  }
  return p;
}

static void *selfJoin(void *p) { *(int *)p = pthread_join(pthread_self(), NULL); return NULL; }

static void *detached(void *p) {
  pthread_mutex_lock(&lock); finished = 1; pthread_cond_signal(&changed); pthread_mutex_unlock(&lock);
  return p;
}

static void *waiter(void *p) {
  pthread_mutex_lock(&lock);
  while (!ready) pthread_cond_wait(&changed, &lock);
  inside++;
  pthread_mutex_unlock(&lock);
  return p;
}

int main(void) {
  pthread_t t[3];
  void *back[2];
  for (long i = 0; i < 2; i++) pthread_create(&t[i], NULL, own, (void *)i);
  for (int i = 0; i < 2; i++) pthread_join(t[i], &back[i]);
  printf("%d %d %d %ld %ld\n", bytes[0], bytes[7], bytes[23], (long)back[0], (long)back[1]);

  for (int i = 0; i < 2; i++) pthread_create(&t[i], NULL, readers, NULL);
  for (int i = 0; i < 2; i++) pthread_join(t[i], NULL);
  printf("%d\n", shared);

  int code = 0;
  pthread_create(&t[0], NULL, selfJoin, &code);
  pthread_join(t[0], NULL);
  printf("%d\n", code == EDEADLK);

  pthread_attr_t a;
  pthread_attr_init(&a);
  pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
  pthread_create(&t[0], &a, detached, NULL);
  pthread_attr_destroy(&a);
  pthread_mutex_lock(&lock);
  while (!finished) pthread_cond_wait(&changed, &lock);
  struct timespec s = {1, 0}, bad = {1, 1000000000};
  int late = pthread_cond_timedwait(&changed, &lock, &s), wrong = pthread_cond_timedwait(&changed, &lock, &bad);
  pthread_mutex_unlock(&lock);
  printf("%d %d %d\n", finished, late == ETIMEDOUT, wrong == EINVAL);

  for (int i = 0; i < 3; i++) pthread_create(&t[i], NULL, waiter, NULL);
  pthread_mutex_lock(&lock); ready = 1; pthread_cond_broadcast(&changed); pthread_mutex_unlock(&lock);
  for (int i = 0; i < 3; i++) pthread_join(t[i], NULL);
  printf("%d\n", inside);

  pthread_mutexattr_t kind;
  pthread_mutex_t m;
  pthread_mutexattr_init(&kind);
  pthread_mutexattr_settype(&kind, PTHREAD_MUTEX_ERRORCHECK);
  pthread_mutex_init(&m, &kind);
  int first = pthread_mutex_unlock(&m), second = pthread_mutex_lock(&m), third = pthread_mutex_lock(&m), busy = pthread_mutex_trylock(&m);
  printf("%d %d %d %d %d\n", first == EPERM, second, third == EDEADLK, busy == EBUSY, pthread_mutex_unlock(&m));
  printf("%d ", pthread_mutex_destroy(&m));
  printf("%d ", pthread_rwlock_wrlock(&rw));
  printf("%d ", pthread_rwlock_wrlock(&rw) == EDEADLK);
  printf("%d ", pthread_rwlock_trywrlock(&rw) == EBUSY);
  printf("%d ", pthread_rwlock_tryrdlock(&rw) == EBUSY);
  printf("%d\n", pthread_rwlock_unlock(&rw));
  return 0;
}
