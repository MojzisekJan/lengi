// mmap with an address. Without MAP_FIXED it is only a wish, with it the pages there would be replaced.
#include <stdio.h>
#include <sys/mman.h>

int main(int argc, char **argv) {
  int flags = MAP_PRIVATE | MAP_ANONYMOUS;
  char *p = mmap(0, 1 << 16, PROT_READ | PROT_WRITE, flags, -1, 0);
  p[0] = 1;
  char *q = mmap(p, 1 << 16, PROT_READ | PROT_WRITE, flags, -1, 0);
  printf("%d %d %d\n", q != MAP_FAILED, p == q, p[0]);
  if (argc > 1) q = mmap(p, 1 << 16, PROT_READ | PROT_WRITE, flags | MAP_FIXED, -1, 0);
}
