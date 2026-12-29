// The overflow checks of GCC with constants. The largest unsigned ones have the bits of a negative number.
#include <stdio.h>
#define MOST 18446744073709551615ul

int main(void) {
  long r;
  int small, o;
  unsigned long u;
  o = __builtin_mul_overflow(-1, MOST, &r);
  printf("%d %ld\n", o, r);
  o = __builtin_add_overflow(0, MOST, &r);
  printf("%d %ld\n", o, r);
  o = __builtin_sub_overflow(-1, MOST, &r);
  printf("%d %ld\n", o, r);
  o = __builtin_add_overflow(5, MOST, &small);
  printf("%d %d\n", o, small);
  o = __builtin_add_overflow(1, MOST, &u);
  printf("%d %lx\n", o, u);
  o = __builtin_add_overflow(-1, MOST, &u);
  printf("%d %lx\n", o, u);
  o = __builtin_mul_overflow(-3, 7, &small);
  printf("%d %d\n", o, small);
}
