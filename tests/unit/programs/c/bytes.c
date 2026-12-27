// Pointers that are copied byte by byte and in parts, and blocks that overlap.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct __attribute__((packed)) Packed { char tag; int *p; int *q; };

int main(void) {
  int a = 1, b = 2;
  struct Packed s = {'x', &a, &b}, t, u[3];
  memcpy(&t, &s, sizeof s);
  printf("%d %d\n", *t.p, *t.q);
  for (size_t i = 0; i < sizeof s; i++) ((char *)&u[1])[i] = ((char *)&t)[i];
  printf("%d %d\n", *u[1].p, *u[1].q);
  memmove((char *)u + 3, &u[1], sizeof s);             // to a lower address
  memmove((char *)u + 5, (char *)u + 3, sizeof s);     // to a higher one, the parts overlap
  memcpy(&t, (char *)u + 5, sizeof s);
  printf("%d %d %c\n", *t.p, *t.q, t.tag);
  struct Packed *h = malloc(2 * sizeof s);
  h[1] = t;
  h = realloc(h, 5 * sizeof s);
  h[4] = h[1];
  memset(&h[1], 0, sizeof s);
  printf("%d %d %d\n", *h[4].p, *h[4].q, h[1].p == NULL);
  int *back;
  memcpy(&back, (char *)&h[4] + 1, sizeof back);
  *back = 7;
  printf("%d\n", a);
  free(h);
}
