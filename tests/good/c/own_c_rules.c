#include <float.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef void nothing;
struct point { int x, y; };
struct value { union { int i; float f; long l; struct point p; } v; int kind; };

static struct point points[5] = { [0 ... 3] = { 1, 2 }, [1].y = 5, [2 ... 4].x = 8 };
static struct value defaults = { .v.f = 2.0f, .kind = 1, .v.i = 5 };

static void initial_values(nothing) {
  int m[3][2] = { [0 ... 2] = { 1, 2 }, [1][0] = 7 };
  struct { int a; union { int i; float f; }; } e = { 1, .f = 3.0f, .i = 9 };
  struct value both = { .v.l = -1, .v.p.y = 3, .v.p.x = 4 };
  union { long l; int i; } list[2] = { [0].l = -1, [0].i = 3, { 4 } };
  for (int i = 0; i < 5; i++) printf("%d,%d ", points[i].x, points[i].y);
  for (int i = 0; i < 3; i++) printf("%d,%d ", m[i][0], m[i][1]);
  printf("\n%d %d %d %d %d %d %ld\n", defaults.v.i, defaults.kind, e.i, both.v.p.x, both.v.p.y, list[0].i, list[1].l);
}

static int labels(int c) {
  int r = 0, i;
  if (c) skip: ;
  r += 5;
  if (r < 10 && c == 2) { c = 3; goto skip; }
  if (c == 4) here: there: ; else r += 100;
  if (c == 5) { c = 4; goto there; }
  switch (c) case 1: ;
  r += 1000;
  for (i = 0; i < 3; i++) next: ;
  r += 10000;
  if (c == 6) { c = 7; i = 1; goto next; }
  if (c == 8) goto here;
  return r;
}

struct entry { unsigned long low : 32, high : 31; long rest : 32; };

static void long_bits(void) {
  struct entry e = { 0xffffffff, 1, -1 };
  unsigned long a = e.low + 1, b = e.low << 4, c = ~e.low, d = -e.low;
  printf("%lx %lx %lx %lx %d %d\n", a, b, c, d, (int)sizeof(e.low + 1), e.high - 2 < 0);
  printf("%d %d\n", e.rest < e.low, (int)(e.low * e.low));
}

#define SHOW(type, member) { \
  type t; \
  memset(&t, 0, sizeof t); \
  t.member = -1; \
  printf("%s %d %d ", #type, (int)sizeof t, (int)_Alignof(type)); \
  for (int i = 0; i < (int)sizeof t; i++) printf("%02x", ((unsigned char *)&t)[i]); \
  puts(""); }

#pragma pack(push, 2)
struct pack2 { unsigned kind : 17; unsigned length : 16; char last; };
struct pack2_long { char c; long x; int b : 9; };
#pragma pack(4)
struct pack4 { int id; unsigned long flags : 40; };
struct pack4_across { char c; long b : 60; int d : 20; };
struct pack4_asked { char c; int b __attribute__((aligned(16))); };
union pack4_union { char c; long b : 33; };
#pragma pack(1)
struct pack1 { int a : 3; long b : 60; char c; };
#pragma pack(pop)
struct asked { char c; int b : 5 __attribute__((aligned(4))); };
struct asked_more { int a : 3; int b : 5 __attribute__((aligned(8))); char c; };
struct __attribute__((packed)) packed { char c; int a : 17; int b : 30; struct point p; };
#ifndef __clang__
#pragma pack(push, 1)
struct zero { int a : 3; int : 0; char c; };
#pragma pack(pop)
enum flags { NONE = 0, ONE = 1, TOP = 0x80000000 };
#endif

#pragma pack(push, 2)
struct __attribute__((aligned(16))) asked_pack { int a[3]; long b; struct point p; };
#pragma pack(pop)
static struct asked_pack asked_pack = { { 1, 2, 3 }, 4, { 5, 6 } };

static void layouts(void) {
  struct asked_pack copy = asked_pack;
  copy.b++;
  copy.p.y += copy.a[2];
  printf("%d %d %ld %d\n", (int)sizeof copy, (int)_Alignof(struct asked_pack), copy.b + asked_pack.b, copy.p.y);
  SHOW(struct pack2, length)
  SHOW(struct pack2_long, b)
  SHOW(struct pack4, flags)
  SHOW(struct pack4_across, d)
  SHOW(struct pack4_asked, b)
  SHOW(union pack4_union, b)
  SHOW(struct pack1, b)
  SHOW(struct asked, b)
  SHOW(struct asked_more, b)
  SHOW(struct packed, b)
#ifndef __clang__
  SHOW(struct zero, c)
  printf("%d\n", ONE - 2 < 0);
#endif
}

typedef int wide __attribute__((aligned(16)));
typedef int low __attribute__((aligned(2)));
typedef struct point wide_point __attribute__((aligned(16)));
static char before = 1;
static wide wide_global = 2;
struct mixed { char c; low l; wide w; wide_point p; };

static int read_low(const low *p) { return *p; }

static void alignments(void) {
  char c = 3;
  wide w = 4;
  _Alignas(64) char text[3] = "ab";
  wide_point a = { 1, 2 };
  struct point b = a;
  short pair[4] = { 0, 5, 0, 0 };
  a = b;
  printf("%d %d %d\n", (int)((uintptr_t)&w % 16), (int)((uintptr_t)&wide_global % 16), (int)((uintptr_t)text % 64));
  printf("%d %d %d %d\n", (int)_Alignof(wide), (int)_Alignof(low), (int)_Alignof(wide_point), (int)_Alignof(text));
  printf("%d %d\n", (int)sizeof(struct mixed), (int)_Alignof(struct mixed));
  printf("%d %d %d %d\n", a.x + b.y, before + c, w + wide_global, read_low((low *)&pair[1]));
}

enum color { RED, GREEN };
enum sign { MINUS = -1, PLUS = 1 };
#define NAME(x) _Generic((x), unsigned: "unsigned", int: "int", unsigned short: "unsigned short", \
  unsigned *: "unsigned *", int *: "int *", const int *: "const int *", const void *: "const void *", default: "other")

static void types(void) {
  enum color c = GREEN;
  enum sign s = PLUS;
  wide w = 1;
  int i = 0;
  const int ci = 1;
  void *v = &i;
  printf("%s, %s, %s, %s, %s\n", NAME(c), NAME(s), NAME(&c), NAME(w), NAME(&w));
  printf("%s, %s, %s\n", NAME(c ? &i : &ci), NAME(c ? v : &ci), NAME(c ? 0 : &ci));
  printf("%s %d %x\n", NAME(u'a'), (int)sizeof u"\U0001F600", (unsigned)u"\U0001F600"[0]);
}

static void floats(void) {
  double least = DBL_MAX;
  if (3.5 < least) least = 3.5;
  printf("%g %g %g %g %d\n", least, DBL_MIN, DBL_EPSILON, -DBL_MAX, (int)2.9L);
}

void own_c_rules(void) {
  int größe = 1;
  initial_values();
  for (int i = 0; i < 8; i++) printf("%d ", labels(i));
  printf("%d\n", größe);
  long_bits();
  layouts();
  alignments();
  types();
  floats();
}
