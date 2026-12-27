// Two threads add to `total`, but not in one step.
#include <pthread.h>

static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER;
static long total;

static void *add(void *arg) {
  for (int i = 0; i < 30; i++) {
    pthread_mutex_lock(&gate);
    long old = total;
    pthread_mutex_unlock(&gate);
    pthread_mutex_lock(&gate);
    total = old + 1;
    pthread_mutex_unlock(&gate);
  }
  return arg;
}

int main(void) {
  pthread_t a, b;
  pthread_create(&a, 0, add, 0);
  pthread_create(&b, 0, add, 0);
  pthread_join(a, 0);
  pthread_join(b, 0);
  return total < 30;
}
