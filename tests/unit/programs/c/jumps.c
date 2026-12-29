/* setjmp and longjmp. With an argument it jumps into a function that has returned,
   with two into one that has returned and runs again. */
#include <setjmp.h>
#include <stdio.h>
#include <string.h>

static jmp_buf outer, inner;
static int depth = 0;

static void down(int n, jmp_buf to) {
  char text[32];
  sprintf(text, "%d deep", n);
  if (n == 0) {
    depth += (int)strlen(text);
    longjmp(to, 0);
  }
  down(n - 1, to);
  puts("never");
}

static int guarded(int n) {
  jmp_buf here;
  volatile int state = 1;
  int what = setjmp(here);
  if (what == 0) {
    int numbers[4] = {n, n + 1, n + 2, n + 3};
    state = numbers[n & 3];
    if (n % 3 == 0) down(n, here);
    if (n % 3 == 1) longjmp(here, n + 10);
  } else {
    int again[4] = {what, what, what, what};
    state += again[n & 3];
  }
  return state;
}

static void leave(void) {
  if (setjmp(outer)) puts("late");
}

static void again(int first) {
  if (!first) longjmp(outer, 1);
  if (setjmp(outer)) puts("late");
}

int main(int argc, char **argv) {
  long sum = 0;
  for (int i = 0; i < 300; i++) sum += guarded(i % 40);
  printf("%ld %d\n", sum, depth);
  volatile int step = 0;
  switch (setjmp(outer)) {
  case 0:
    if (sigsetjmp(inner, 1) == 0) {
      step = 1;
      siglongjmp(inner, 5);
    }
    step += 10;
    longjmp(outer, 7);
  case 7:
    printf("step %d\n", step);
    break;
  default:
    puts("wrong");
  }
  if (argc > 2) {
    again(1);
    again(0);
  }
  if (argc > 1) {
    leave();
    longjmp(outer, 1);
  }
  return 0;
}
