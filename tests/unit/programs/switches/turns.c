/* What happens when no choice is made (`--switches:first`): a thread runs until it waits. The argument says which case. */
#define _GNU_SOURCE
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
static int ends[2];
static atomic_int counter;

static void add(void) { atomic_fetch_add(&counter, 1); }

static void *receives(void *p) {
  char c;
  if (read(ends[0], &c, 1) == 1) puts("message");
  return p;
}

static void *says(void *p) { puts("second"); return p; }

static void *works(void *p) {
  volatile int sum = 0;
  for (int i = 0; i < 10000; i++) sum += i;
  puts("first");
  return p;
}

static void *counts(void *p) {
  for (int i = 0; i < 100; i++) add();
  return p;
}

static void *replaces(void *p) { environ = p; return p; }

/* The receiver waits. Atomic operations are no reason to ask whether its file is ready, so the other thread comes first. */
static void messages(void) {
  pthread_t a, b;
  if (pipe(ends) != 0) return;
  pthread_create(&a, NULL, receives, NULL);
  usleep(1);
  pthread_create(&b, NULL, says, NULL);
  if (write(ends[1], "x", 1) != 1) return;
  for (int i = 0; i < 100; i++) add();
  pthread_join(a, NULL);
  pthread_join(b, NULL);
}

/* The time that a thread may run in a loop begins when it gets its turn, not in the work of the thread before. */
static void patience(int rounds) {
  pthread_t a, b;
  pthread_create(&a, NULL, works, NULL);
  pthread_create(&b, NULL, says, NULL);
  volatile int sum = 0;
  for (int i = 0; i < rounds; i++) sum += i;
  pthread_join(a, NULL);
  pthread_join(b, NULL);
}

/* The choices in the child are not those of the first process, whose error needs none. */
static void child(void) {
  pthread_t a, b;
  pid_t pid = fork();
  if (pid == 0) {
    pthread_create(&a, NULL, counts, NULL);
    pthread_create(&b, NULL, counts, NULL);
    pthread_join(a, NULL);
    pthread_join(b, NULL);
    _exit(0);
  }
  waitpid(pid, NULL, 0);
  free(&counter);
}

static void race(void) {
  pthread_t a;
  char *own[] = {NULL};
  pthread_create(&a, NULL, replaces, own);
  environ = own;
  pthread_join(a, NULL);
}

int main(int argc, char **argv) {
  setvbuf(stdout, NULL, _IONBF, 0);
  switch (argv[1][0]) {
  case 'm': messages(); break;
  case 'p': patience(argc > 2 ? atoi(argv[2]) : 15000); break;
  case 'c': child(); break;
  case 'r': race(); break;
  }
  return 0;
}
