#include <stdio.h>
typedef __int128 i128;
typedef unsigned __int128 u128;
struct Pair { char c; u128 v; };
static const u128 limit = 1000;
static i128 below[2] = {-7, 1};

static unsigned long sum = 1469598103934665603ul;
static void note(u128 v) {
  sum = (sum ^ (unsigned long)v) * 1099511628211ul;
  sum = (sum ^ (unsigned long)(v >> 64)) * 1099511628211ul;
}
static void show(const char *what, u128 v) { printf("%s %016lx%016lx\n", what, (unsigned long)(v >> 64), (unsigned long)v); }
static u128 twice(u128 v) { return v + v; }

int main(void) {
  unsigned long parts[] = {0, 1, 2, 63, 0x7fffffffffffffff, 0x8000000000000000, 0xffffffffffffffff, 0x123456789abcdef0, 1000000007};
  int n = sizeof parts / sizeof parts[0];
  for (int i = 0; i < n * n; i++)
    for (int k = 0; k < n * n; k++) {
      u128 a = (u128)parts[i / n] << 64 | parts[i % n], b = (u128)parts[k / n] << 64 | parts[k % n];
      i128 x = a, y = b;
      note(a + b); note(a - b); note(a * b); note(a & b); note(a | b); note(a ^ b); note(~a); note(-a);
      note((a < b) | (a <= b) << 1 | (a > b) << 2 | (a >= b) << 3 | (a == b) << 4 | (a != b) << 5);
      note((x < y) | (x <= y) << 1 | (x > y) << 2 | (x >= y) << 3);
      if (b) { note(a / b); note(a % b); }
      if (y && !(y == -1 && a == (u128)1 << 127)) { note(x / y); note(x % y); }
      note(a << (k & 127)); note(a >> (k & 127)); note(x >> (k & 127));
      double d = a, e = x;
      float f = a, g = x;
      note(*(unsigned long *)&d); note(*(unsigned long *)&e); note(*(unsigned *)&f); note(*(unsigned *)&g);
    }
  printf("%lx\n", sum);
  unsigned long carry = 0xffffffffffffffff, low;
  u128 product = (u128)carry * carry + carry;
  low = product; carry = product >> 64;
  printf("%lx %lx\n", low, carry);
  struct Pair p = {1, 5}, q = p;
  q.v += 7; q.v <<= 100; q.v--;
  show("field", q.v); show("post", q.v++); show("pre", ++q.v);
  low += product; low *= (u128)3;
  i128 m = -5; m /= 2; show("minus", m); show("mixed", m + 1u); show("twice", twice(m));
  show("real", (i128)-1e30); show("choice", p.c ? m : 3);
  printf("%lx %d %d %d %zu %zu\n", low, !m, m && 1, m ? 4 : 5, sizeof(u128), sizeof(struct Pair));
  u128 many[3] = {1, 2, 3};
  for (int i = 0; i < 3; i++) many[0] += many[i];
  show("many", many[0]); printf("%d\n", (int)many[1]);
  show("global", limit * below[0]); show("second", below[1]);
  unsigned __int128 whole = {9}; __uint128_t named = whole * 2; show("named", named);
  return 0;
}
