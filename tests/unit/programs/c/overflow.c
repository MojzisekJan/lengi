// The overflow checks of GCC with every mixture of these types. The number is the one of the compiled program.
#include <stdio.h>
static unsigned long hash = 14695981039346656037ul;
static void add(unsigned long x) { hash = (hash ^ x) * 1099511628211ul; }
static const unsigned long values[] = { 0, 1, 2, 127, 255, 0x7fffffff, 0x80000000, 0xffffffff, 0x7ffffffffffffffful,
                                        0x8000000000000000ul, 0x8000000000000001ul, 0xfffffffffffffffful, 3037000500ul };
#define RESULT(R, a, b) { R r; \
  add(__builtin_add_overflow(a, b, &r)); add(r); \
  add(__builtin_sub_overflow(a, b, &r)); add(r); \
  add(__builtin_mul_overflow(a, b, &r)); add(r); }
#define PAIR(A, B) { A a = values[i]; B b = values[k]; \
  RESULT(signed char, a, b) RESULT(unsigned short, a, b) RESULT(int, a, b) RESULT(unsigned, a, b) \
  RESULT(long, a, b) RESULT(unsigned long, a, b) }
#define ROW(A) PAIR(A, signed char) PAIR(A, int) PAIR(A, unsigned) PAIR(A, long) PAIR(A, unsigned long)
int main(void) {
  int n = sizeof(values) / sizeof(values[0]);
  for (int i = 0; i < n; i++)
    for (int k = 0; k < n; k++) { ROW(signed char) ROW(int) ROW(unsigned) ROW(long) ROW(unsigned long) }
  printf("%lx\n", hash);
}
