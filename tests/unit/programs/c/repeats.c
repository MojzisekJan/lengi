/* Arrays of variable length, jumps backwards, signals and functions that run at the end. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <setjmp.h>
#include <signal.h>
#include <unistd.h>
static jmp_buf place;
static int vla(int n) {
  int sum = 0;
  for (int i = 1; i <= n; i++) {
    int a[i];
    for (int k = 0; k < i; k++) a[k] = k * i;
    sum += a[i - 1] + (int)sizeof a;
  }
  return sum;
}
static int again(int n) {
  int i = 0, sum = 0;
back:;
  int one = i;
  int *p = &one;
  int two[i + 1];
  two[i] = *p;
  sum += two[i] + *p;
  if (++i < n) goto back;
  return sum;
}
static int leaves(int n) {
  volatile int deep = 0;
  if (setjmp(place) != 0) return deep;
  int a[n];
  a[n - 1] = 7;
  deep = a[n - 1];
  longjmp(place, 1);
}
static int blocks(int n) {
  int sum = 0;
  char *last = 0;
  for (int i = 1; i <= n; i++) {
    char *p = __builtin_alloca(i);
    memset(p, i, i);
    if (last) sum += last[0];
    last = p;
  }
  return sum + last[n - 1];
}
static volatile sig_atomic_t seen;
static void on(int s) { seen = seen * 10 + (s == SIGUSR1 ? 1 : 2); }
static void nested(int s) { seen = seen * 10 + 3; raise(SIGUSR1); seen = seen * 10 + 4; (void)s; }
static void last(void) { puts("last"); }
static void first(void) { puts("first"); atexit(last); }
static void tail(void) { puts("tail"); fflush(stdout); }
int main(void) {
  volatile double x = 0.1, y = 10, z = -1;
  volatile float f = 0.1f, g = 10, h = -1;
  printf("%a %a\n", fma(x, y, z), (double)fmaf(f, g, h));
  printf("%a %a\n", fma(-x, y, z), fma(x, y, -z));
  printf("%d %d %d %d\n", vla(5), again(4), leaves(3), blocks(6));
  signal(SIGUSR1, on);
  signal(SIGUSR2, nested);
  raise(SIGUSR2);
  kill(getpid(), SIGUSR1);
  printf("%d\n", (int)seen);
  signal(SIGUSR1, SIG_IGN);
  raise(SIGUSR1);
  printf("%d %d\n", (int)seen, signal(SIGUSR1, SIG_DFL) == SIG_IGN);
  int s = -7; unsigned u = 7;
  printf("%d %d %u %u\n", s / 2, s % 2, u / 2, (unsigned)s % u);
  atexit(tail);
  atexit(first);
  int (*pf)(const char *) = puts;
  pf("through a pointer");
  exit(3);
}
