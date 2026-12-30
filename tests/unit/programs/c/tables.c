// Long lists of numbers as initial values, of all sizes, with gaps, and inside of structs and arrays.
#include <stdio.h>

#define T(x) x, -(x), (x) * 3, (x) * 1000003
#define ROW(x) T(x), T(x + 1), T(x + 2), T(x + 3), T(x + 4), T(x + 5), T(x + 6), T(x + 7), T(x + 8)
static signed char bytes[] = {ROW(1)};
static const unsigned short shorts[50] = {ROW(5)};
static int ints[40] = {[2] = 7, [4] = ROW(9)};
static long longs[] = {ROW(11L << 33)};
static struct { char c; int a[37]; short tail; } record = {'c', {ROW(4)}, 9};
static unsigned rows[2][36] = {{ROW(2)}, {ROW(6)}};
static enum { A, B = 7 } names[33] = {[0 ... 32] = B};
static _Bool flags[33] = {[0 ... 31] = 5};

int main(void) {
  int local[36] = {ROW(3)};
  unsigned long sum[9] = {0};
  for (int i = 0; i < 36; i++) {
    sum[0] = sum[0] * 31 + bytes[i];
    sum[1] = sum[1] * 31 + shorts[i];
    sum[2] = sum[2] * 31 + ints[i];
    sum[3] = sum[3] * 31 + longs[i];
    sum[4] = sum[4] * 31 + record.a[i];
    sum[5] = sum[5] * 31 + rows[1][i] - rows[0][i];
    sum[6] = sum[6] * 31 + local[i];
  }
  for (int i = 0; i < 33; i++) sum[7] += names[i], sum[8] += flags[i];
  for (int i = 0; i < 9; i++) printf("%lu\n", sum[i]);
  printf("%zu %d %d %d %d %d\n", sizeof longs, shorts[49], ints[0], ints[2], record.a[36], record.tail);
  ints[5]++;
  printf("%d\n", ints[5]);
}
