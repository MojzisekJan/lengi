/* Pointers to a struct without members, which has size 0 for GCC. */
#include <stdio.h>
struct Empty {};

int main(int argc, char **argv) {
  struct Empty a[3], *p = a, *q = a;
  volatile int two = 2;
  char *start = (char *)a;
  void *v = start;
  q++;
  printf("%d %d %d %d %d\n", (int)((char *)(p + 1) - start), (int)((char *)(p + two) - start),
         (int)((char *)&p[two] - start), (int)((char *)q - start), (int)((char *)(v + 1) - start));
  fflush(stdout);
  if (argc > 1) printf("%d\n", (int)(q - p));
}
