/* Indexes with a distance that does not fit 64 bits. The number of arguments chooses one of them. */
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  long *a = malloc(8 * sizeof(long));
  for (int i = 0; i < 8; i++) a[i] = i + 1;
  long *end = a + 8;
  unsigned long back = -5;
  long all = 1L << 61;   /* times 8 is 2 to the power of 64 */
  volatile long far = all;
  printf("%ld %ld %ld %ld\n", a[0], end[-1], end[(long)back], *(end - 1));
  fflush(stdout);
  switch (argc) {
  case 1: break;
  /* the value of the first element without the check */
  case 2: printf("%ld\n", a[far]); break;
  case 3: printf("%ld\n", a[1L << 61]); break;
  case 4: printf("%ld\n", *(a + far)); break;
  }
  free(a);
  return 0;
}
