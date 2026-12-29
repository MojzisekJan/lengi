// Initial values with elements that are left out, in front, between and behind.
#include <stdio.h>

struct Point { int x, y; };
static char large[1 << 22] = {[7] = 1, [(1 << 22) - 1] = 2};
static const struct Point points[6] = {[2] = {1, 2}, [4].y = 3};
static int grid[3][4] = {[1] = {[2] = 5}, [2][3] = 6};
static int open[] = {[3] = 7, 8, [1] = 9};
struct List { int n; short all[5]; };
static struct List list = {.all = {[1] = 1, [3] = 3}, .n = 2};
struct Tail { int n; short all[]; };
static struct Tail tail = {3, {[2] = 5}};
static struct Tail tails = {.all = {[1] = 7, [4] = 9}};

int main(void) {
  volatile int four = 4;
  int here[6] = {[1] = four, [4] = four + 1};
  struct Point some[3] = {[1].x = four};
  long sum = 0;
  for (int i = 0; i < 1 << 22; i += 4093) sum += large[i];
  printf("%ld %d %d\n", sum, large[7], large[(1 << 22) - 1]);
  for (int i = 0; i < 6; i++) printf("%d,%d ", points[i].x, points[i].y);
  puts("");
  for (int i = 0; i < 12; i++) printf("%d ", grid[i / 4][i % 4]);
  printf("%zu", sizeof open / sizeof *open);
  for (int i = 0; i < 5; i++) printf(" %d", open[i]);
  printf("\n%d", list.n);
  for (int i = 0; i < 5; i++) printf(" %d", list.all[i]);
  for (int i = 0; i < 3; i++) printf(" %d", tail.all[i]);
  for (int i = 0; i < 5; i++) printf(" %d", tails.all[i]);
  puts("");
  for (int i = 0; i < 6; i++) printf("%d ", here[i]);
  printf("%d %d %d\n", some[0].y, some[1].x, some[2].x);
}
