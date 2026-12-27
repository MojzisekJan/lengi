// Types with a lower alignment, and the place of a function that was declared before.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef long long V __attribute__((vector_size(16)));
typedef long long Loose __attribute__((vector_size(16), aligned(1)));
typedef struct { int a, b; } Pair;
typedef Pair LoosePair __attribute__((aligned(1)));
static int last(const int *p, int n);
int main(void) {
  char *p = malloc(40);
  for (int i = 0; i < 40; i++) p[i] = (char)i;
  V v = *(const Loose *)(p + 1);
  Pair q = *(const LoosePair *)(p + 3);
  *(Loose *)(p + 21) = v;
  ((LoosePair *)(p + 9))->b = 7;
  printf("%d %x %x %d %d\n", ((char *)&v)[15], q.a, q.b, p[21], p[13]);
  free(p);
  int a[2] = {1, 2};
  return last(a, 3);
}
static int last(const int *p, int n) {
  return p[n - 1];
}
