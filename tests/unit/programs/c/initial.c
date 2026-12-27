// Initial values of arrays and structs.
#include <stdio.h>
#include <string.h>

typedef struct { int x, y; } Point;
typedef struct { Point a, b; int list[3]; } Pair;
typedef struct { char tag; union { int i; double d; struct { short lo, hi; }; }; unsigned f : 3, : 2, g : 5; } Mixed;
typedef struct { } Empty;
typedef struct { int n; char text[]; } Tail;
typedef struct { Empty e; int z; } Holds;

static Tail tail = {3, "abc"};
static int table[] = {[2] = 5, 6, [0] = 1, [5 ... 7] = 9, [6] = 4};
static const char *names[4] = {[1] = "one", [3] = "three"};
static Pair fixed = {1, 2, 3, 4, 5, 6};
static Pair partly = {.b = {7}, .list[1] = 8, 9};
static int grid[2][3] = {1, 2, 3, 4}, other[][2] = {{1}, {2, 3}, 4};
static int *inside = &grid[1][0], (*row)[3] = grid + 1;
static long distance = &((Point *)0)->y - (int *)0;
static double real = 1 / 2 + 1 / 2.0;
static unsigned char wraps = 300, *address = (unsigned char *)&table[1] + 4;

static int next(void) { static int n; return ++n; }
static void show(const Pair *p) { printf("%d %d %d %d %d %d %d\n", p->a.x, p->a.y, p->b.x, p->b.y, p->list[0], p->list[1], p->list[2]); }

int main(void) {
  printf("%d %s %zu\n", tail.n, tail.text, sizeof table / sizeof *table);
  for (int i = 0; i < 8; i++) printf("%d ", table[i]);
  printf("%d %s %d %s\n", names[0] == NULL, names[1], names[2] == NULL, names[3]);
  show(&fixed);
  show(&partly);
  printf("%d %d %d %zu %d %d\n", grid[1][0], grid[1][1], other[2][0], sizeof other / sizeof *other, *inside, (*row)[0]);
  printf("%ld %g %d %d\n", distance, real, wraps, *(int *)address);
  Point p = {next(), next()}, q = p;
  Pair whole = {p, .b = q, {next(), [2] = next()}}, again = {.a = p, .a.y = 50};
  show(&whole);
  show(&again);
  Mixed m = {'m', {.hi = 3}, 9, 33}, n = {.d = 2.5, .g = 7}, k = {'k', 5};
  printf("%d %d %d %d %g %d %d\n", m.tag, m.hi, m.f, m.g, n.d, n.g, k.i);
  Holds h = {{}, 4}, g = {.z = 6};
  printf("%d %d %zu\n", h.z, g.z, sizeof(Empty));
  Point points[] = {p, {8}, [3] = q, (Point){1, 2}};
  printf("%zu %d %d %d %d\n", sizeof points / sizeof *points, points[0].y, points[1].x, points[2].x, points[4].y);
  int zero[4] = {}, one[1] = {{3}}, scalar = {4}, big[300] = {[299] = 1};
  printf("%d %d %d %d %d\n", zero[3], one[0], scalar, big[299], big[298]);
  struct { const char *s; char t[8]; int (*f)(void); } r = {"s", "text", next}, u;
  u = r;
  printf("%s %s %d\n", u.s, u.t, u.f());
  Pair copy = *&whole, *at = &(Pair){.list = {[1] = copy.a.x}};
  printf("%d %d\n", at->list[1], ((Pair){.b.x = 6}).b.x);
  for (int i = 0; i < 2; i++) { int fresh[3] = {i}; printf("%d%d ", fresh[0], fresh[2]); fresh[2] = 9; }
  puts("");
}
