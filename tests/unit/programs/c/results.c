/* Results of the C library and the system that programs ask for. The argument says which ones. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <setjmp.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#ifdef __linux__
#include <sys/epoll.h>
#include <sys/timerfd.h>
#endif
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
static FILE *first, *second;
static int count;
static sigjmp_buf place;
static struct pair { int key, number; } pairs[300];

static void libraries(void) {
  void *none = dlopen("libthatnobodyhas.so", RTLD_NOW);
  char *text = dlerror();
  int isNamed = text && strstr(text, "libthatnobodyhas.so") != 0;
  printf("%d %d %d\n", none == 0, isNamed, dlerror() == 0);
}

static void *useSecond(void *p) {
  flockfile(second);
  fputs("x", second);
  funlockfile(second);
  return p;
}

static void *addMany(void *p) {
  for (int i = 0; i < 50; i++) {
    flockfile(first);
    flockfile(first);
    count++;
    funlockfile(first);
    funlockfile(first);
  }
  return p;
}

static void files(void) {
  pthread_t t;
  first = fopen("/dev/null", "w");
  second = fopen("/dev/null", "w");
  flockfile(first);
  pthread_create(&t, NULL, useSecond, NULL);
  pthread_join(t, NULL);
  funlockfile(first);
  pthread_create(&t, NULL, addMany, NULL);
  addMany(NULL);
  pthread_join(t, NULL);
  printf("%d\n", count);
  fclose(first);
  fclose(second);
}

static void lostOutput(void) {
  dup2(open("/dev/full", O_WRONLY), 1);
  printf("text");
  errno = 0;
  int result = fflush(stdout), why = errno, before = ferror(stdout) != 0;
  clearerr(stdout);
  fprintf(stderr, "%d %d %d %d\n", result, why == ENOSPC, before, ferror(stdout));
}

static void variables(void) {
  char *own[] = {"Q=1", "R=3", 0};
  environ = own;
  setenv("A", "2", 1);
  printf("%s %d %s\n", getenv("Q"), getenv("HOME") == 0, getenv("A"));
  setenv("Q", "4", 0);
  printf("%s ", getenv("Q"));
  setenv("Q", "5", 1);
  unsetenv("R");
  printf("%s %d %s\n", getenv("Q"), getenv("R") == 0, own[0]);
  fflush(stdout);
  if (system("echo \"[$Q$R$A]\"") != 0) puts("no shell");
  execl("/bin/sh", "sh", "-c", "echo \"[$A$R$Q]\"", (char *)0);
}

/* Every entry of `environ` gets to the children, also a name that is there twice and one without a value. */
static void entries(void) {
  char *own[] = {"Q=1", "Q=2", "word", "=x", 0};
  char *args[] = {"env", 0};
  pid_t child;
  environ = own;
  if (system("/usr/bin/env | grep -c -i lengi") != 256) puts("no shell");
  if (posix_spawn(&child, "/usr/bin/env", 0, 0, args, own) != 0) puts("no child");
  waitpid(child, 0, 0);
  execv("/usr/bin/env", args);
}

static void onAbort(int sig) { if (write(1, "handler\n", 8) != 8) _exit(1); }
static void jumpBack(int sig) { siglongjmp(place, 1); }

static void aborts(void) {
  int status;
  signal(SIGABRT, onAbort);
  pid_t child = fork();
  if (child == 0) abort();
  waitpid(child, &status, 0);
  printf("%d\n", WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT);
  signal(SIGABRT, jumpBack);
  if (sigsetjmp(place, 1) == 0) abort();
  puts("back");
}

static void ignored(void) {
  struct sigaction old;
  sigaction(SIGINT, NULL, &old);
  printf("%d %d %d\n", old.sa_handler == SIG_IGN, signal(SIGINT, onAbort) == SIG_IGN, signal(SIGUSR1, onAbort) == SIG_DFL);
}

static void mappings(void) {
  int file = open("/etc/passwd", O_RDONLY);
  errno = 0;
  void *p = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0);
  printf("%d %d ", p == MAP_FAILED, errno == EACCES);
  errno = 0;
  p = mmap(0, 4096, PROT_READ, MAP_ANONYMOUS, -1, 0);
  printf("%d %d ", p == MAP_FAILED, errno == EINVAL);
  p = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE, file, 0);
  errno = 0;
  int result = munmap(p, 0);
  printf("%d %d %d\n", result, errno == EINVAL, munmap(p, 4096));
  close(file);
}

static void mistakes(void) {
#ifdef __linux__
  cpu_set_t set;
  sigset_t signals;
  char *end = "kept";
  errno = 0;
  int result = sched_getaffinity(0, 4, &set);
  printf("%d %d ", result, errno == EINVAL);
  errno = 0;
  strtol("12", &end, 1);
  printf("%s %d ", end, errno == EINVAL);
  sigfillset(&signals);
  errno = 0;
  result = sigaddset(&signals, 32);
  printf("%d %d %d ", sigismember(&signals, 32), result, errno == EINVAL);
  int s = socket(AF_INET, SOCK_DGRAM, 0), value;
  socklen_t size = -1;
  errno = 0;
  result = getsockopt(s, SOL_SOCKET, SO_TYPE, &value, &size);
  printf("%d %d\n", result, errno == EINVAL);
#endif
}

static void limits(void) {
#ifdef __linux__
  static struct epoll_event events[1000001];
  errno = 0;
  int result = timerfd_create(99, 0);
  printf("%d %d ", result, errno == EINVAL);
  errno = 0;
  result = posix_fallocate(1, 0, 0);
  printf("%d %d ", result == EINVAL, errno);
  result = epoll_wait(epoll_create1(0), events, 1000001, 0);
  printf("%d %d\n", result, errno);
#endif
}

static int byKey(const void *a, const void *b) { return ((const struct pair *)a)->key - ((const struct pair *)b)->key; }

/* Allocates until malloc gives nil: only for lengi with --max-heap. */
static void sortWithoutMemory(void) {
  int isSorted = 1;
  for (int i = 0; i < 300; i++) pairs[i] = (struct pair){(i * 7) % 11, i};
  for (int size = 1 << 20; size > 0; size /= 2)
    while (malloc(size)) ;
  qsort(pairs, 300, sizeof pairs[0], byKey);
  for (int i = 1; i < 300; i++) {
    struct pair a = pairs[i - 1], b = pairs[i];
    if (a.key > b.key || a.key == b.key && a.number > b.number) isSorted = 0;
  }
  printf("%d\n", isSorted);
}

int main(int argc, char **argv) {
  switch (argv[1][0]) {
  case 'l': libraries(); break;
  case 'm': { errno = 0; int file = mkstemp("bad"); printf("%d %d\n", file, errno == EINVAL); break; }
  case 'f': files(); break;
  case 'o': lostOutput(); break;
  case 'v': variables(); break;
  case 'd': entries(); break;
  case 'a': aborts(); break;
  case 'i': ignored(); break;
  case 'p': mappings(); break;
  case 'w': mistakes(); break;
  case 'e': limits(); break;
  case 's': sortWithoutMemory(); break;
  }
  return 0;
}
