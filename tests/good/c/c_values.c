// Values that need a look at how often something is computed, and built-in functions.
#include <stdio.h>
#define P(x) printf("%s %ld\n", #x, (long)(x))

struct Node { struct Node *next; int v; };
static int set(int *p) { *p = 4; return 7; }

void c_values(void) {
  int i = i = 3;                  // the variable in its own initial value
  P(i);
  int x = (set(&x), 5);
  P(x);
  struct Node n = { .next = &n, .v = 2 };
  P(n.next->v);
  int old = (int){ 6 }++;
  P(old);

  int r, big = 100000;
  long l = 5;
  unsigned u;
  unsigned char c;
  P(__builtin_add_overflow(big, l, &r));
  P(r);
  P(__builtin_add_overflow(200, big - 99900, &c));
  P(c);
  P(__builtin_sub_overflow(big, 1, &u));
  P(u);
  P(__builtin_sub_overflow(-big, 1, &u));
  P(__builtin_mul_overflow(4000000000u, 2u, &r));

  double nan = __builtin_nan("");
  P(__builtin_isunordered(1.0, nan));
  P(__builtin_isunordered(1.0, 2.0));
  P(__builtin_islessgreater(1.0, 2.0));
  P(__builtin_isnormal(1e-310));
  P(__builtin_isnormal(1.0));
  P(__builtin_copysignf(1.5f, -2.0f) * 2);
}

void c_write_nothing(void) {
  printf("%d ", (int)fwrite("abc", 1, 0, stdout));
  printf("%d ", (int)fwrite("abc", 0, 5, stdout));
  printf("%d\n", (int)fwrite("abc", 1, 2, stdout));
}

struct Bits { unsigned b : 3; unsigned long w : 31; unsigned f : 32; };

// a value of a narrow bit field becomes int, also behind an assignment
void c_bit_values(void) {
  struct Bits s = { 0 };
  P((s.b = 0) - 1 < 0);
  P((s.b += 1) - 2 < 0);
  P(++s.b - 5 < 0);
  s.b++;
  P((0, s.b) - 7 < 0);
  P((s.w = 1) - 2 < 0);
  P((s.f = 1) - 2 < 0);
  P((unsigned)(s.b = 1) - 2 < 0);
  P((unsigned)s.b - 2 < 0);
}

// an assembly line that only aligns the code does nothing
int c_aligned(int n) {
  int sum = 0;
#if defined(__x86_64__) || defined(__aarch64__)
  __asm__(".p2align 5");
#endif
  while (n > 0) sum += n--;
  return sum;
}
