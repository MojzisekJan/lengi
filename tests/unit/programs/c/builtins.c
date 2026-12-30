// The built-in functions of GCC and Clang, and atomic variables.
#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int calls;
static double next(double x) { calls++; return x; }
static _Atomic int counter = 5;
static _Atomic unsigned bits = 0xf0;
static _Atomic long total;

static int sum(int n) {
  int *p = __builtin_alloca(n * sizeof(int)), s = 0;
  for (int i = 0; i < n; i++) p[i] = i;
  for (int i = 0; i < n; i++) s += p[i];
  return s;
}

int main(void) {
  double values[] = {0.0, -1.5, INFINITY, -INFINITY, NAN};
  for (int i = 0; i < 5; i++) {
    double x = values[i];
    printf("%d%d%d%d%d ", __builtin_isnan(x) != 0, __builtin_isinf(x) != 0, __builtin_isinf_sign(x), __builtin_isfinite(x) != 0,
           __builtin_signbit(x) != 0);
    printf("%d%d%d%d%d%d\n", __builtin_isgreater(x, 0.0), __builtin_isgreaterequal(x, 0.0), __builtin_isless(x, 0.0),
           __builtin_islessequal(x, 0.0), __builtin_islessgreater(x, 0.0), __builtin_isunordered(x, 0.0));
  }
  float small = 1e-40f;
  double numbers[] = {NAN, INFINITY, -3, 1e-310, -0.0};
  for (int i = 0; i < 5; i++) printf("%d ", __builtin_fpclassify(1, 2, 3, 4, 5, next(numbers[i])));
  printf("%d %d %d\n", __builtin_fpclassify(1, 2, 3, 4, 5, small), fpclassify(small) == FP_SUBNORMAL, calls);
  calls = 0;
  int seen = __builtin_isnan(next(2.0)) || __builtin_isfinite(next(1.0));
  printf("%d %d\n", seen, calls);
  printf("%x %x %llx\n", __builtin_bswap16(0x1234), __builtin_bswap32(0x12345678), (unsigned long long)__builtin_bswap64(0x123456789abcdef0ull));
  printf("%d %d %d\n", sum(10), sum(100), __builtin_constant_p(3) + __builtin_constant_p("a"));
  printf("%d\n", __builtin_types_compatible_p(int, const int) * 10 + __builtin_types_compatible_p(int *, long *));
  printf("%d %s\n", __builtin_types_compatible_p(int (*)(int), int (*)(long)), __builtin_choose_expr(1, "first", 2));

  float usual = __builtin_nanf("0x7fc00000"), empty = __builtin_nanf("");
  double wide = __builtin_nan("0");
  unsigned bits32[2];
  unsigned long long bits64;
  memcpy(bits32, &usual, 4);
  memcpy(bits32 + 1, &empty, 4);
  memcpy(&bits64, &wide, 8);
  printf("%x %x %llx\n", bits32[0], bits32[1], bits64);

  int v = 10, old;
  printf("%d ", __sync_fetch_and_add(&v, 1));
  printf("%d ", __sync_sub_and_fetch(&v, 3));
  printf("%d ", __sync_fetch_and_or(&v, 6));
  printf("%d ", __sync_and_and_fetch(&v, 12));
  printf("%d ", __sync_xor_and_fetch(&v, 5));
  printf("%d ", __sync_or_and_fetch(&v, 16));
  printf("%d ", __sync_bool_compare_and_swap(&v, 25, 1));
  printf("%d ", __sync_bool_compare_and_swap(&v, 25, 2));
  printf("%d ", __sync_val_compare_and_swap(&v, 1, 3));
  printf("%d ", __sync_val_compare_and_swap(&v, 1, 4));
  printf("%d ", __sync_lock_test_and_set(&v, 9));
  __sync_synchronize();
  __sync_lock_release(&v);
  printf("%d\n", v);

  int in = 7, out, want = 7;
  __atomic_store(&v, &in, __ATOMIC_SEQ_CST);
  __atomic_load(&v, &out, __ATOMIC_ACQUIRE);
  in = 8;
  __atomic_exchange(&v, &in, &old, __ATOMIC_SEQ_CST);
  printf("%d %d ", out, old);
  in = 9;
  want = 1;
  int done = __atomic_compare_exchange(&v, &want, &in, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
  printf("%d %d ", done, want);
  printf("%d ", __atomic_compare_exchange(&v, &want, &in, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST));
  __atomic_thread_fence(__ATOMIC_SEQ_CST);
  __atomic_signal_fence(__ATOMIC_SEQ_CST);
  printf("%d ", __atomic_fetch_sub(&v, 1, __ATOMIC_RELAXED));
  printf("%d ", __atomic_and_fetch(&v, 12, __ATOMIC_RELAXED));
  printf("%d ", __atomic_or_fetch(&v, 3, __ATOMIC_RELAXED));
  printf("%d ", __atomic_xor_fetch(&v, 1, __ATOMIC_RELAXED));
  printf("%d %d\n", __atomic_always_lock_free(4, 0) && __atomic_is_lock_free(4, &v), __atomic_always_lock_free(97, 0));

  int a = counter++, b = ++counter, c = counter--, d = --counter;
  counter += 10;
  counter -= 3;
  int e = (counter = 20);
  printf("%d %d %d %d %d %d ", a, b, c, d, e, counter);
  bits |= 1;
  bits &= ~0x10u;
  unsigned f = (bits ^= 0xff), g = (bits |= 0x100), h = (bits &= 0x10e);
  printf("%x %x %x %x ", f, g, h, bits);
  total += 1L << 40;
  printf("%ld ", total--);
  printf("%d ", atomic_exchange(&counter, 1));
  printf("%d\n", atomic_fetch_add(&counter, 2));
}
