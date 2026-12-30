// With --lost-updates: a write is lost although so many others came in between that lengi has dropped those to freed memory.
#include <pthread.h>
#include <stdlib.h>

static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static int total, turn;

static void *add(void *p) {
  pthread_mutex_lock(&m);
  while (turn != 1) pthread_cond_wait(&changed, &m);
  total += 5;
  turn = 2;
  pthread_cond_signal(&changed);
  pthread_mutex_unlock(&m);
  return p;
}

int main(void) {
  pthread_t t;
  pthread_create(&t, NULL, add, NULL);
  pthread_mutex_lock(&m);
  int old = total;
  turn = 1;
  pthread_cond_signal(&changed);
  pthread_mutex_unlock(&m);
  pthread_mutex_lock(&m);
  while (turn != 2) pthread_cond_wait(&changed, &m);
  pthread_mutex_unlock(&m);
  for (int k = 0; k < 120; k++) {
    long long *p = malloc(8000);
    for (int i = 0; i < 1000; i++) p[i] = i;
    free(p);
  }
  pthread_mutex_lock(&m);
  total = old + 1;
  pthread_mutex_unlock(&m);
  pthread_join(t, NULL);
  return 0;
}
