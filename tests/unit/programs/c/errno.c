// What failed calls leave in errno, and that others do not change it.
#include <errno.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>

static void show(const char *name) {
  printf("%s %s\n", name, errno == 0 ? "-" : errno == EDOM ? "EDOM" : errno == ERANGE ? "ERANGE" : errno == ENOMEM ? "ENOMEM" : "?");
  errno = 0;
}

int main(void) {
  volatile double big = 1000, zero = 0, below = -1, x;
  volatile float small = -1, y;
  volatile size_t huge = PTRDIFF_MAX;
  void *volatile p;
  errno = 0;
  x = exp(big); show("exp");
  x = log(zero); show("log");
  x = sqrt(below); show("sqrt");
  y = sqrtf(small); show("sqrtf");
  x = pow(big, big); show("pow");
  x = ldexp(big, 5000); show("ldexp");
  x = ldexp(big, -5000); show("ldexp");
  x = ldexp(zero, 5000); show("ldexp");
  p = malloc(huge); show("malloc");
  p = calloc(huge, 16); show("calloc");
  p = realloc(0, huge); show("realloc");
  p = mmap(0, (size_t)1 << 62, PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0); show("mmap");
  errno = ERANGE;
  x = sin(big), p = malloc(1), free(p);
  show("kept");
}
