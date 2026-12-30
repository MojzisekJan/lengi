// Assignments with an operator, `++` and `--` for `_Atomic` variables of all types.
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>

static _Atomic int product = 1;
static _Atomic double sum;
static _Atomic(char *) end;
static char text[64];
static int calls;

static _Atomic int *place(void) {
  calls++;
  return &product;
}

static void *work(void *arg) {
  for (int i = 0; i < 20; i++) {
    product *= 3;
    sum += 0.5;
    end++;
  }
  return arg;
}

int main(void) {
  _Atomic int i = 5;
  i *= 3;
  i /= 2;
  i <<= 2;
  i ^= 1;
  printf("%d ", i);
  printf("%d ", i %= 10);
  printf("%d ", i >>= 1);
  i += 2.75;
  printf("%d\n", i);
  _Atomic unsigned char c = 200;
  int is = (c *= 2);
  printf("%d %d ", is, c);
  printf("%d\n", c /= 3);
  _Atomic float f = 1.5f;
  float before = f++;
  printf("%g %g ", before, f);
  printf("%g ", --f);
  printf("%g\n", f /= 4);
  _Atomic double nan = 0.0;
  nan /= 0.0;
  nan += 1;
  printf("%d\n", nan != nan);
  int numbers[8] = {0, 1, 2, 3, 4, 5, 6, 7};
  int *_Atomic p = numbers;
  int *first = p++;
  p += 4;
  p -= 2;
  printf("%d %d ", *first, *p);
  printf("%d ", *--p);
  printf("%d ", *p--);
  printf("%d\n", *p);
  _Atomic _Bool b = 0;
  b += 5;
  printf("%d ", b);
  b--;
  printf("%d ", b);
  b |= 2;
  printf("%d\n", b);
  struct { _Atomic long n; } s = {7};
  s.n *= s.n;
  *place() %= 5;
  printf("%ld %d\n", s.n, calls);
  end = text;
  pthread_t threads[3];
  for (int k = 0; k < 3; k++) pthread_create(&threads[k], 0, work, 0);
  for (int k = 0; k < 3; k++) pthread_join(threads[k], 0);
  unsigned expected = 1;
  for (int k = 0; k < 60; k++) expected *= 3;
  printf("%d %g %d\n", product == (int)expected, sum, (int)(end - text));
}
