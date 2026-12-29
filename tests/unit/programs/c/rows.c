/* The row behind the last one of an array of arrays may become a pointer. An argument chooses a wrong use of it. */
#include <stdio.h>
int grid[3][4];
char *words[3];

static int between(int *first, int *end) { return (int)(end - first); }

int main(int argc, char **argv) {
  volatile int all = 3;
  int n = 0, m = 0, cube[2][2][4] = {{{0}}};
  for (int *p = grid[0]; p < grid[3]; p++) n++;
  for (int *p = grid[0]; p != grid[all]; p++) m++;
  printf("%d %d %d %d\n", n, m, between(cube[1][0], cube[1][2]), between(grid[0], grid[all]));
  fflush(stdout);
  int *end = grid[all];
  switch (argc > 1 ? argv[1][0] : ' ') {
  case 'a': printf("%d\n", grid[all][0]); break;
  case 'b': grid[all][0] = 1; break;
  case 'c': end = &grid[all][0]; break;
  case 'd': printf("%d\n", *end); break;
  case 'e': *end = 1; break;
  case 'f': end = grid[all + 1]; break;
  case 'g': end = (int *)words[all]; break;
  }
  return end == 0;
}
