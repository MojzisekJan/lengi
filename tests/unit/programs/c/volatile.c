// A volatile place that is a statement of its own is read. Without `volatile` nothing is read.
#include <stdio.h>
#include <stdlib.h>
struct Port { int plain; volatile int state; volatile int all[2]; };

int main(int argc, char **argv) {
  char *p = malloc(4);
  struct Port *q = malloc(sizeof *q), *none = 0;
  volatile int *r = malloc(sizeof(int));
  volatile int n = 1;
  int a = 0;
  *r = q->state = q->all[1] = 2;
  *r;
  (void)n;
  q->state, q->all[1], a++;
  -*r + n;
  &none->state, none->all;           // only the address
  switch (argc > 1 ? argv[1][0] : 0) {
    case 'a': free(p); *(volatile char *)p; break;
    case 'b': free((void *)r); (void)*r; break;
    case 'c': free(q); q->state; break;
    case 'd': free(q); q->all[a]; break;
    case 'e': free(q); a + -q->state, a++; break;
    case 'f': free(q); n && q->state; break;
    default: free(p); *p; (void)q->plain; free(q); q->plain, q->all;
  }
  printf("end %d\n", a);
}
