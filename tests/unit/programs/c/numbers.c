// Conversions, shifts, division and rounding.
#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static volatile int three = 3, minus = -7;
static volatile double half = 2.5, low = -2.5;

int main(void) {
  printf("%d %d %u %d\n", minus / three, minus % three, (unsigned)minus / three, minus >> 1);
  printf("%d %d %d %d\n", (int8_t)200, (uint8_t)-1, (short)70000, (unsigned short)-1 > 0);
  printf("%d %d %d\n", -1 < 0u, (long)-1 < 0u, sizeof(int) > -1);
  printf("%d %d %d %u\n", (int)half, (int)low, (char)(half * 40), (unsigned)(half * 1e9));
  printf("%g %g %g %g %g %g\n", floor(low), ceil(low), trunc(low), round(low), rint(low), nearbyint(half));
  printf("%g %g %g\n", floorf(2.7f), ceilf(2.2f), truncf(-2.7f));
  printf("%.17g %.17g %g\n", fma(0.1, 10.0, -1.0), 0.1 * 10.0 - 1.0, (double)fmaf(2.0f, 3.0f, 1.0f));
  printf("%g %g %g %g\n", fmod(-7.5, 2.0), remainder(7.5, 2.0), copysign(3.0, -0.0), fmin(NAN, 2.0));
  int e;
  double m = frexp(48.0, &e), whole, part = modf(-3.25, &whole);
  printf("%g %d %g %g %g\n", m, e, ldexp(0.75, 6), part, whole);
  printf("%.9g %.17g %d\n", 0.1f, (double)0.1f, 0.1f == 0.1);
  printf("%lld %llu %g\n", (long long)-9.99e17, (unsigned long long)1.8e19, (double)ULLONG_MAX);
  printf("%d %d %d %d\n", abs(-5), (int)labs(-6L), div(-7, 2).quot, (int)ldiv(-7, 2).rem);
  printf("%d %d %d %d\n", __builtin_clz(1u), __builtin_ctzll(1ull << 40), __builtin_popcount(255), __builtin_clzl(1ul));
  struct { signed s : 5; unsigned u : 5; long long w : 40; _Bool b : 1; } f = {17, 33, 1ll << 39, 2};
  printf("%d %d %lld %d\n", f.s, f.u, (long long)f.w, f.b);
  f.u -= 2;
  f.s++;
  int old = f.u++;
  printf("%d %d %d\n", old, f.s, f.u);
  _Bool t = 0.1, z = (void *)0;
  int i = 5;
  i += 2.7;
  i <<= 2;
  i ^= 0xf;
  i %= 7;
  char c = 127;
  c += 2;
  printf("%d %d %d %d\n", t, z, i, c);
  printf("%ld %ld %lx %d\n", strtol("0x1f", NULL, 0), strtol("-12abc", NULL, 10), strtoul("777", NULL, 8), atoi(" 42 "));
  printf("%g %a %e %G %.0f %#x %+d %05d|%-5d|%5.1f\n", strtod("1.5e3x", NULL), 1.0, 12345.678, 1e-10, 2.5, 255, 7, -42, 42, 3.14159);
}
