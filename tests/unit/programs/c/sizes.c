/* Types larger than 2 GB. The number of arguments chooses an access that is too large. */
#include <stdio.h>
#include <stdlib.h>
typedef char Row[5000000000];
struct Big { int first; char rest[3000000000]; int last; };

static int firstOf(struct Big b) { return b.first; }

int main(int argc, char **argv) {
  Row *r = (Row *)4096;
  volatile int one = 1;
  unsigned long start = (unsigned long)r;
  printf("%lu %lu %lu %lu\n", (unsigned long)(r + 1) - start, (unsigned long)(r + one) - start,
         (unsigned long)&r[1] - start, (unsigned long)&r[one] - start);
  printf("%zu %lu\n", sizeof(struct Big), (unsigned long)&((struct Big *)r)->last - start);
  fflush(stdout);
  struct Big *a = malloc(16), *b = malloc(16);
  a->first = b->first = 5;
  if (argc == 2) *a = *b;
  if (argc == 3) printf("%d\n", firstOf(*b));
  printf("%d\n", a->first);
  free(a);
  free(b);
}
