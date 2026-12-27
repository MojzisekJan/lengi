// One thread fills `data` and sets `ready`, the other one waits for `ready` and reads `data`. ORDERED makes it right.
#include <pthread.h>
#include <stdio.h>

#ifdef ORDERED
#define SET __ATOMIC_RELEASE
#define GET __ATOMIC_ACQUIRE
#else
#define SET __ATOMIC_RELAXED
#define GET __ATOMIC_RELAXED
#endif

static int data;
static int ready, turns;

static void *fill(void *arg) {
  data = 42;
  __atomic_fetch_add(&turns, 1, __ATOMIC_RELAXED);
  __atomic_store_n(&ready, 1, SET);
  return arg;
}

int main(void) {
  pthread_t t;
  int one = 1;
  pthread_create(&t, NULL, fill, NULL);
  while (!__atomic_load_n(&ready, GET)) {}
  printf("%d\n", data);
  while (!__atomic_compare_exchange_n(&turns, &one, 2, 1, GET, __ATOMIC_RELAXED)) one = 1;
  pthread_join(t, NULL);
  printf("%d\n", __atomic_exchange_n(&turns, 0, SET));
}
