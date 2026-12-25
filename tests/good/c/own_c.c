#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(x) do { if (!(x)) { printf("line %d: %s\n", __LINE__, #x); failed++; } } while (0)

struct point { int x, y; };
int nim_double(int x);
int c_shared = 5;
static int failed;

int c_add(int a, int b) { return a + b; }

struct point c_middle(struct point a, struct point b) {
  struct point m = { (a.x + b.x) / 2, .y = (a.y + b.y) / 2 };
  return m;
}

int c_visit(int n, int (*f)(int, void *), void *data) {
  int last = 0;
  for (int i = 1; i <= n; i++) last = f(nim_double(i), data);
  return last;
}

int c_count(void) {
  static int count = 10;
  c_shared++;
  return count++;
}

static int kind(int x) {
  switch (x) {
    case 1: case 2: x += 10; /* falls through */
    case 3: return x;
    case 10 ... 20: { int y = x; while (y > 12) { if (y == 15) continue_here: break; y--; } return y; }
    default: break;
  }
  if (x == 99) goto continue_there;
  return -1;
continue_there:
  return 100;
}

static int sum(int n, ...) {
  va_list list, copy;
  int total = 0;
  va_start(list, n);
  va_copy(copy, list);
  for (int i = 0; i < n; i++) total += va_arg(list, int);
  va_end(list);
  total += va_arg(copy, int);
  va_end(copy);
  return total;
}

static int print(char *dest, size_t size, const char *format, ...) {
  va_list list;
  va_start(list, format);
  int n = vsnprintf(dest, size, format, list);
  va_end(list);
  return n;
}

static double mixed(const char *types, ...) {
  va_list list;
  double r = 0;
  va_start(list, types);
  for (; *types; types++) {
    if (*types == 'd') r += va_arg(list, double);
    else if (*types == 'l') r += (double)va_arg(list, long);
    else r += *va_arg(list, int *);
  }
  va_end(list);
  return r;
}

struct flags { unsigned a : 3; int b : 5; unsigned long long c : 40; unsigned char d; };
union number { unsigned u; float f; unsigned char bytes[4]; };
enum color { RED, GREEN = 5, BLUE, BELOW = -2 };
struct tree { struct tree *left, *right; int value; };
typedef struct { char name[8]; union { int i; struct { short lo, hi; }; }; int list[]; } record;

static struct tree *insert(struct tree *t, int value) {
  if (!t) {
    t = calloc(1, sizeof *t);
    t->value = value;
  } else if (value < t->value) t->left = insert(t->left, value);
  else t->right = insert(t->right, value);
  return t;
}

static int depth(const struct tree *t) {
  int l = t ? depth(t->left) : -1, r = t ? depth(t->right) : -1;
  return t ? 1 + (l > r ? l : r) : 0;
}

static void drop(struct tree *t) {
  if (t) { drop(t->left); drop(t->right); free(t); }
}

static int compare(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }

static void sort(int *a, int n, int (*f)(const void *, const void *)) {
  for (int i = 1; i < n; i++)
    for (int k = i; k > 0 && f(&a[k - 1], a + k) > 0; k--) { int t = a[k]; a[k] = a[k - 1]; a[k - 1] = t; }
}

static const char *const names[] = { "zero", "one", [3] = "three" };
static int matrix[2][3] = { { 1, 2, 3 }, 4, 5 };
static struct { struct point p[2]; const char *s; int (*f)(int, int); } nested = { { { 1, 2 }, { .y = 4 } }, "text", c_add };
static int *inside = &matrix[1][1];

int c_checks(void) {
  int i = 5, a[] = { 5, 3, 9, 1 };
  unsigned u = 1;
  signed char sc = (signed char)200;
  char text[16] = "abc", *p = text;

  CHECK(i++ + ++i == 12 && i == 7);
  CHECK((i -= 2, i * 2) == 10);
  CHECK(-1 > u && sc == -56 && (unsigned char)sc >> 4 == 12);
  CHECK((i & 1 ? 10 : 20) == 10 && !(i && 0) && (i || (i = 0)));
  CHECK(-7 / 2 == -3 && -7 % 2 == -1 && 7u % 4 == 3 && -8 >> 1 == -4);
  CHECK(2147483647 + i < 0);
  CHECK((1ull << 63) >> 62 == 2 && ~0u == 4294967295u);
  CHECK((int)3.99 == 3 && 1 / 2.0f == 0.5 && 0.1f != 0.1);
  while (*p) p++;
  CHECK(p - text == 3 && text[15] == 0 && sizeof text == 16 && *--p == 'c');
  *p++ = 'x';
  CHECK(!strcmp(text, "abx") && p[-1] == 'x' && 2[text] == 'x');
  sort(a, sizeof a / sizeof *a, compare);
  CHECK(a[0] == 1 && a[1] == 3 && a[2] == 5 && a[3] == 9);

  CHECK(kind(1) == 11 && kind(3) == 3 && kind(18) == 15 && kind(12) == 12 && kind(99) == 100 && kind(50) == -1);
  CHECK(sum(3, 1, 2, 3) == 7);
  CHECK(mixed("dlp", 1.5, 2L, &i) == 8.5);
  CHECK(print(text, sizeof text, "%d-%s-%.1f", 12, "ab", 2.5) == 9 && !strcmp(text, "12-ab-2.5"));

  struct flags f = { 7, -3, 1ull << 39, 255 };
  f.a++;
  f.b -= 13;
  CHECK(f.a == 0 && f.b == -16 && f.c == 549755813888 && f.d == 255 && sizeof f == 8);
  union number n = { .f = 1.0f };
  CHECK(n.u == 0x3f800000 && n.bytes[3] == 0x3f);
  CHECK(BLUE == 6 && (enum color)BELOW < RED);

  record *r = malloc(sizeof *r + 3 * sizeof(int));
  *r = (record){ "rec", .lo = 1, .hi = 2 };
  for (i = 0; i < 3; i++) r->list[i] = i * i;
  CHECK(r->i == 0x20001 && r->list[2] == 4 && offsetof(record, hi) == 10 && sizeof(record) == 12);
  free(r);

  struct tree *t = NULL;
  int values[] = { 5, 2, 8, 1, 9, 10 };
  for (i = 0; i < 6; i++) t = insert(t, values[i]);
  CHECK(depth(t) == 4 && t->right->right->right->value == 10);
  drop(t);

  CHECK(!names[2] && !strcmp(names[3], "three") && matrix[1][2] == 0 && *inside == 5);
  CHECK(nested.p[1].x == 0 && nested.p[1].y == 4 && nested.f(2, 3) == 5 && nested.s[1] == 'e');
  int (*table[2])(int, int) = { c_add, &c_add };
  CHECK((*table[0])(1, 2) + table[1](3, 4) == 10);

  int count = 4, squares[count];
  for (i = 0; i < count; i++) squares[i] = i * i;
  CHECK(squares[3] == 9 && sizeof squares == 16);
  struct point q = c_middle((struct point){ 2, 2 }, (struct point){ 4, 6 }), *s = &q;
  CHECK(s->x == 3 && c_middle(q, q).y == 4);
  i = 0;
  do { if (i == 2) continue; i += 1; } while (i++ < 6);
  CHECK(i == 8 || i == 7);
  int k = __builtin_popcount(0xff) + __builtin_ctz(8);
  CHECK(k == 11 && ({ int z = k; z + 1; }) == 12);
  q = ({ ({ c_middle(q, q); }); });
  CHECK(q.x == 3 && q.y == 4);
  switch (k) { case 11: k = 1; }
  char word[] = "word";
  CHECK(word[3] == 'd' && sizeof word == 5 && (double)18446744073709551615ull > 1e19);
  return failed;
}
