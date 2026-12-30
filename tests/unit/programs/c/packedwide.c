/* Integers of 128 bits in a packed struct. The number of arguments chooses a pointer that is not aligned. */
#include <stdio.h>
#include <stdlib.h>

struct __attribute__((packed)) Inner { char tag; __int128 wide; __int128 list[2]; int small; };
struct Outer { char first; struct Inner inner; };

int main(int argc, char **argv) {
  static struct Outer s;
  s.inner.wide = 5;
  s.inner.wide += 2;
  s.inner.wide++;
  s.inner.list[1] -= 3;
  s.inner.list[argc > 0] *= 2;
  s.inner.small += (__int128)4;
  printf("%d %d %d\n", (int)s.inner.wide, (int)s.inner.list[1], s.inner.small);
  fflush(stdout);
  if (argc > 1) {
    char *block = calloc(1, 64);
    __int128 *p = (__int128 *)(block + 4);
    *p += 1;   /* the address does not fit the type */
    free(block);
  }
  return 0;
}
