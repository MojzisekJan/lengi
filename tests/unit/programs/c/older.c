// Parts of C that are rare today, and extensions of GCC.
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>

int add();
int scale(a, b, list) short a; int b; int list[]; { return a * b + list[1]; }
int (*pick())() { return add; }
int add(a, b) int a, b; { return a + b; }

typedef struct { int n; struct { int x, y; } p[3]; const char *name; } Shape;
static Shape *fixed = &(Shape){.n = 2, .p[1].y = 5, .p[2] = {7, 8}, .name = "fixed"};
enum Big { Small = -3, Next, Far = 1u << 30, After };
typedef int Hi __attribute__((mode(HI)));
typedef unsigned Si __attribute__((mode(SI)));
_Static_assert(sizeof(Hi) == 2 && sizeof(Si) == 4, "sizes");

#define KIND(x) _Generic((x), int: "int", long: "long", double: "double", char *: "text", default: "other")

static int run(const unsigned char *code) {        // a computed goto, as interpreters have it
  static const void *const to[] = {&&stop, &&inc, &&twice, &&jump};
  int acc = 0, i = 0;
  goto *to[code[i++]];
inc: acc++; goto *to[code[i++]];
twice: acc *= 2; goto *to[code[i++]];
jump: i = acc > 9 ? 5 : 0; goto *to[code[i++]];
stop: return acc;
}

static long many(int n, ...) {
  va_list l, m;
  long s = 0;
  va_start(l, n);
  va_copy(m, l);
  for (int i = 0; i < n; i++) s += va_arg(l, long);
  for (int i = 0; i < n; i++) s *= 1 + va_arg(m, long) % 2;
  va_end(l);
  va_end(m);
  return s;
}

static int count;
static int once(void) { return ++count; }

int main(void) {
  int two[] = {3, 4};
  printf("%d %d %d\n", scale(3, 5, two), add(2, 3), pick()(20, 22));
  printf("%d %d %d %d %s\n", fixed->n, fixed->p[1].y, fixed->p[2].x, fixed->p[2].y, fixed->name);
  printf("%d %d %d\n", Next, After, (int)offsetof(Shape, p[2].y));
  printf("%s %s %s %s %s\n", KIND(1), KIND(1L), KIND(1.0), KIND((char *)0), KIND(1.0f));
  printf("%d\n", run((const unsigned char[]){1, 1, 2, 1, 3, 2, 0}));
  printf("%ld\n", many(3, 1L, 2L, 3L));
  int k = once() ?: 7, z = 0 ?: 9;
  printf("%d %d %d\n", k, z, count);
  __auto_type w = 5L;
  __typeof__(w) x = w * 2;
  printf("%ld %zu %zu\n", x, sizeof(__typeof__(two)), sizeof (int[3]){1, 2, 3});
  int y = ({ int t = 4; t * t; });
  printf("%d %s\n", y, __func__);
  switch (y) { case 1 ... 9: puts("low"); break; case 10 ... 20: puts("middle"); break; default: puts("high"); }
  char cells[2][6] = {"ab", {'c', [3] = 'd'}};
  printf("%s %s %d\n", cells[0], cells[1], cells[1][3]);
  Shape s = *fixed, t = (s.n = 4, s);
  t.p[0].x += s.p[2].y--;
  printf("%d %d %d\n", t.n, t.p[0].x, s.p[2].y);
  (void)(y > 3 ? once() : 0), y > 100 && once(), y || once();
  y ? (void)once() : (void)0;
  printf("%d\n", count);
  printf("%d %d %d\n", 7 != 7u, 5u >= 6u, (int)(1.5 * 2.0 - 0.5 + 1.0) == 3 && 1.5 <= 1.5 && 2.5 >= 3.0);
  printf("%ls|%6ls|%-6.2ls|%lc %d\n", L"wide", L"abc", L"abc", L'x', (int)sizeof(U"ab"));
}
