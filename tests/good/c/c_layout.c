// Structs, alignment and the integer types behind enums.
#include <stddef.h>
#include <stdio.h>
#define P(x) printf("%s %ld\n", #x, (long)(x))

// the pragma where the struct is, not where the function is called
#pragma pack(push, 1)
static int packedLocal(void) { struct L { char c; int i; } l; return sizeof(l); }
#pragma pack(pop)
static int plainLocal(void) { struct L { char c; int i; } l; return sizeof(l); }
static int inside(void) {
#pragma pack(push, 2)
  struct L { char c; int i; } l;
#pragma pack(pop)
  struct M { char c; int i; } m;
  return sizeof(l) * 100 + sizeof(m);
}
static int left(void) {
  int x = 1;
#pragma pack(1)
  return x;
}
struct Behind { char c; long i; };
#pragma pack()
struct Again { char c; long i; };
#pragma pack(push, r16, 2)
struct ByName { char c; int i; };
#pragma pack(pop, r16)

// attributes behind a declarator belong to this one only
typedef int Wide __attribute__((aligned(16))), Usual;
struct OfUsual { char c; Usual u; };
struct OfPointer { char c; int *__attribute__((aligned(16))) p; };
struct OfMode { int __attribute__((mode(QI))) small; long next; };
typedef __int128 Big;
struct OfBig { char c; Big b; };

enum __attribute__((packed)) Large { Seventy = 70000 };
enum __attribute__((packed)) Mixed { Minus = -1, Plus = 40000 };
enum __attribute__((packed)) Short { Low = -200 };

void c_layout(void) {
  P(packedLocal());
  P(plainLocal());
  P(inside());
  P(left());
  P(sizeof(struct Behind));
  P(sizeof(struct Again));
  P(sizeof(struct ByName));
  P(_Alignof(Usual));
  P(sizeof(struct OfUsual));
  P(offsetof(struct OfPointer, p));
  P(sizeof(((struct OfMode *)0)->small));
  P(offsetof(struct OfBig, b));
  P(sizeof(enum Large));
  P(sizeof(enum Mixed));
  P(sizeof(enum Short));
  enum Large l = Seventy;
  enum Mixed m = Plus;
  P(l);
  P(m);
}
