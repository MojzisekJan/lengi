// Threads that wait for each other at a barrier, and two functions of the C library.
#define _GNU_SOURCE
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
static pthread_barrier_t barrier;
static int parts[3], last;
static void *work(void *arg) {
  int me = (int)(long)arg;
  for (int round = 0; round < 3; round++) {
    parts[me] = round + me;
    if (pthread_barrier_wait(&barrier) == PTHREAD_BARRIER_SERIAL_THREAD) last++;
    int sum = 0;
    for (int i = 0; i < 3; i++) sum += parts[i];
    if (sum != 3 * round + 3) printf("wrong sum %d\n", sum);
    pthread_barrier_wait(&barrier);
  }
  return 0;
}
int main(void) {
  pthread_t t[3];
  char key[4] = "abc";
  pthread_barrier_init(&barrier, 0, 3);
  for (long i = 0; i < 3; i++) pthread_create(&t[i], 0, work, (void *)i);
  for (int i = 0; i < 3; i++) pthread_join(t[i], 0);
  pthread_barrier_destroy(&barrier);
  explicit_bzero(key, 3);
  printf("%d %d %d\n", last, key[0], posix_fallocate(-1, 0, 1) != 0);
}
