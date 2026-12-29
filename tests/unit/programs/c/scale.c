// ldexp with powers at the ends of int.
#include <limits.h>
#include <math.h>
#include <stdio.h>

int main(void) {
  volatile double x = 0.1, least = 0x1p-1074;
  volatile int low = INT_MIN, high = INT_MAX;
  printf("%g %g %g\n", ldexp(x, low), ldexp(-x, low), ldexp(x, high));
  printf("%a %d %d\n", ldexp(least, 2097), ldexp(1.5, -1074) == 0x1p-1073, ldexp(x, -1070) == 0x1p-1073);
}
