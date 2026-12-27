// Functions of math.h with float, and those with three numbers.
#include <math.h>
#include <stdio.h>
int main(void) {
  float x = 0.7f, y = -0.3f;
  float r[] = { asinf(x), acosf(x), atanf(x), sinhf(x), coshf(x), tanhf(x), exp2f(x), expm1f(x), log1pf(x), cbrtf(x),
    asinhf(x), acoshf(1 + x), atanhf(x), erff(x), erfcf(x), tgammaf(x), lgammaf(x), rintf(2.5f), nearbyintf(3.5f),
    hypotf(x, y), nextafterf(x, y), remainderf(5, 3), fmaf(x, y, 2) };
  for (int i = 0; i < sizeof(r) / sizeof(r[0]); i++) printf("%.4f ", r[i]);
  printf("%a %a %a %a %a\n", rint(-2.5), nearbyint(0.5), nextafter(1, 2), remainder(-7.5, 2), fma(0.1, 10, -1));
}
