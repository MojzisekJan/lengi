/* Arrays of length 0 and 1 at the end of packed structs. Programs use them for more elements. */
#include <stdio.h>
#include <stdlib.h>
struct __attribute__((packed)) One { char tag; unsigned short item[1]; };
struct Pair { int a, b; };
struct __attribute__((packed)) None { char tag; struct Pair item[0]; };
struct Plain { int count; int item[1]; };

int main(int argc, char **argv) {
  volatile int two = 2;
  struct One *one = calloc(1, 16);
  one->item[0] = 7;
  one->item[1] = 8;
  one->item[two] = 9;
  unsigned short *first = &one->item[0];
  printf("%d %d %d %d\n", one->item[0], one->item[1], one->item[two], *(char *)first);
  struct None *none = calloc(1, 32);
  none->item[0].a = 5;
  none->item[two].b = 6;
  struct Pair copy = none->item[two];
  copy.a = 11;
  printf("%d %d %d\n", none->item[0].a, copy.b, copy.a);
  fflush(stdout);
  if (argc > 1) printf("%d\n", ((struct Plain *)((char *)none + 1))->item[0]);
  free(one);
  free(none);
}
