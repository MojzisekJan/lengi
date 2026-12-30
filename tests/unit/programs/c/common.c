// Functions of the C library that no other test calls.
#define _GNU_SOURCE
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <sched.h>
#include <sys/wait.h>
#include <unistd.h>

static void show(const char *format, ...) {
  va_list list;
  char text[20];
  va_start(list, format);
  vprintf(format, list);
  va_end(list);
  va_start(list, format);
  vfprintf(stdout, format, list);
  va_end(list);
  va_start(list, format);
  vsprintf(text, format, list);
  va_end(list);
  fputs(text, stdout);
}

int main(void) {
  show("%d %s\n", 5, "x");
  printf("%lld %ld %lld %lld %llu\n", llabs(-5LL), atol("12x"), atoll("-7"), strtoll("0x1f", 0, 0), strtoull("99", 0, 10));

  void *p = aligned_alloc(64, 128);
  sigset_t all, one, old;
  sigfillset(&all);
  printf("%d %d %d %d\n", (int)((size_t)p % 64), sigismember(&all, SIGINT), sysconf(_SC_PAGESIZE) == getpagesize(), sched_yield());
  free(p);
  fflush(stdout);
  FILE *again = fdopen(dup(1), "w");
  fputs("g\n", again);
  fclose(again);

  posix_spawnattr_t a;
  pid_t group;
  posix_spawnattr_init(&a);
  sigemptyset(&one);
  sigaddset(&one, SIGUSR1);
  posix_spawnattr_setsigdefault(&a, &one);
  posix_spawnattr_getsigdefault(&a, &old);
  posix_spawnattr_setpgroup(&a, 7);
  posix_spawnattr_getpgroup(&a, &group);
  printf("%d %d %d\n", sigismember(&old, SIGUSR1), sigismember(&old, SIGINT), (int)group);
  printf("%d %d %d\n", posix_spawnattr_destroy(&a), getpgid(0) > 0, getpgid(0) == getpgid(getpid()));

  fflush(stdout);
  int status = 0;
  pid_t child = fork();
  if (child == 0) _exit(3);
  int isChild = wait4(child, &status, 0, 0) == child;
  printf("%d %d\n", isChild, WEXITSTATUS(status));
  fflush(stdout);
  child = fork();
  if (child == 0) {
    char *args[] = {"echo", "hi", 0}, *none[] = {0};
    execve("/bin/echo", args, none);
    _exit(1);
  }
  putc_unlocked('u', stdout);
  putchar_unlocked(' ');
  printf("%d ", wait(&status) == child);
  printf("%d %d\n", WEXITSTATUS(status), wait(0));
  return WEXITSTATUS(status);
}
