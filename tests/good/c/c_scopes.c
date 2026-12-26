// Where a name, a tag or an enum constant is known.
#include <stddef.h>
#include <stdio.h>
#define P(x) printf("%s %ld\n", #x, (long)(x))

struct S { char c; };
struct T;

struct Outer { struct Tagged { long x; }; int y; };     // Tagged is a tag, no member
typedef struct { long a; } Named;
struct OfNamed { Named; int y; };                       // the same with the name of a type

static int sameTag(void) { struct S { int a[5]; }; struct S; return sizeof(struct S); }
static int laterTag(void) { struct S; struct S *p = 0; struct S { long a, b; }; return sizeof(*p); }
static int hidesTag(void) { struct T { long a, b, c; }; return sizeof(struct T); }
struct T { int a; };

static int inParameters(struct Loc { int a, b; } *p, enum { Forty = 40, More } k) {
  struct Loc q = *p;
  return q.b + k + More + (int)sizeof(struct Loc);
}
struct Loc { char c; };

int counter = 5;
static int fileVariable(void) { static int counter = 7; { extern int counter; return counter; } }

typedef int A;
static void conditions(void) {
  if (sizeof(enum { A = 9 }) == 4) P(A);
  A x = 6;                     // a type again
  P(x);
  if (sizeof(enum { A = 3 }) == 1) ; else P(A);
  switch (sizeof(enum { A = 4 })) case A: P(A);
  while (sizeof(enum { A = 2 }) && x > 5) x -= A;
  do x++; while (sizeof(enum { A = 1 }) == A);
  for (int A = 0; A < 1; A++) if (1) ;
  A y = 1;
  P(x);
  P(y);
}

void c_scopes(void) {
  P(sizeof(struct Outer));
  P(offsetof(struct OfNamed, y));
  P(sizeof(struct OfNamed));
  P(sameTag());
  P(laterTag());
  P(hidesTag());
  P(sizeof(struct T));
  int pair[2] = { 1, 2 };
  P(inParameters((void *)pair, 40));
  P(sizeof(struct Loc));
  P(fileVariable());
  conditions();
}
