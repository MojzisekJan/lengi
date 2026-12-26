/* Correct C near the errors that --array-bounds finds. */
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define container_of(p, type, member) ((type *)((char *)(p) - offsetof(type, member)))

struct link { struct link *next; };
struct node { int id; char name[8]; struct link link[2]; int last; };
struct first { char name[8]; int id; };
struct open0 { int n; int v[0]; };
struct open1 { int n; int v[1]; };
struct open { int n; int v[]; };
union word { unsigned char b[4]; unsigned int u; unsigned char all[8]; };
struct matrix { double m[3][4]; int used; };
struct regs { union { struct { unsigned char lo, hi; } h; unsigned char b[2]; unsigned int w; }; int flags; };
struct bits { unsigned a : 3; char c[3]; int d; };
struct outer { struct first f; int more; };

static int endPointer(struct node *n) {
  int c = 0;
  for (char *p = n->name, *end = n->name + sizeof n->name; p != end; p++) c += *p;
  return c;
}

static int fromMember(struct node *n) {
  struct link *l = &n->link[1];
  struct node *m = container_of(l - 1, struct node, link);
  struct node *k = container_of(n->name, struct node, name);
  return m->id + k->last;
}

static int fromFirst(char *name) { return ((struct first *)name)->id; }

static int asVoid(void *p) {
  struct first *f = p;
  return f->id;
}

static int openEnds(void) {
  struct open0 *a = malloc(sizeof *a + 12);
  struct open1 *b = malloc(sizeof *b + 12);
  struct open *c = malloc(sizeof *c + 12);
  int *p = a->v, *q = b->v, *r = c->v, s = 0;
  for (int i = 0; i < 3; i++) { p[i] = i; q[i] = 2 * i; r[i] = 3 * i; b->v[i + 1] = 4 * i; }
  for (int i = 0; i < 3; i++) s += *p++ + *q++ + *r++;
  free(a); free(b); free(c);
  return s;
}

/* The block is larger than its struct, so the last array has more room than its type says. */
struct chunk { struct chunk *next; unsigned char data[8]; };
static int largeChunk(void) {
  struct chunk *c = malloc(sizeof *c + 100);
  unsigned char *p = c->data;
  memset(c->data, 1, 100);
  int r = p[99] + c->data[7];
  free(c);
  return r;
}

/* A word is read at the start of an array of bytes. */
struct tag { unsigned char name[2], kind[2]; int n; };
static int wordAtStart(void) {
  struct tag t = { { 1, 0 }, { 0, 0 }, 3 };
  return *(int *)(void *)t.name + t.n;
}

static int unions(void) {
  union word w;
  struct regs r = { { { 1, 2 } }, 3 };
  unsigned char *p = w.b, *q = r.b;
  int s = 0;
  for (int i = 0; i < 8; i++) p[i] = (unsigned char)i;
  r.w = 0x04030201;
  for (int i = 0; i < 4; i++) s += q[i];
  return s + w.all[7];
}

static int flat(void) {
  struct matrix m;
  double *p = &m.m[0][0], *q = m.m[0], s = 0;
  for (int i = 0; i < 12; i++) p[i] = i;
  for (int i = 0; i < 12; i++) s += q[i];
  double (*row)[4] = m.m;
  for (int i = 0; i < 3; i++) s += row[i][3] + *(*(m.m + i) + 1);
  return (int)s;
}

static int wholeObject(void) {
  struct first f, g;
  struct outer o, p;
  memset(f.name, 0, sizeof f);
  f.id = 4;
  memcpy(g.name, f.name, sizeof g);
  memset(&o, 1, sizeof o);
  memcpy(p.f.name, o.f.name, sizeof p);
  struct node n;
  memset(n.name, 0, sizeof n - offsetof(struct node, name));
  return g.id + p.more + n.last + memcmp(f.name, g.name, sizeof f);
}

static int asBytes(void) {
  struct first f = { "seven", 7 };
  unsigned char out[sizeof f];
  const unsigned char *p = (const unsigned char *)&f;
  int s = 0;
  for (size_t i = 0; i < sizeof f; i++) out[i] = p[i];
  for (size_t i = 0; i < sizeof f; i++) s += out[i] == p[i];
  return s;
}

static int texts(void) {
  struct node n = { 1, "1234567", { { 0 }, { 0 } }, 2 };
  char copy[8];
  strcpy(copy, n.name);
  n.name[7] = 0;
  strncpy(n.name, "abcdefgh", sizeof n.name);
  n.name[7] = 0;
  return (int)strlen(n.name) + snprintf(n.name, sizeof n.name, "%d", 12345678) + (copy[6] == '7');
}

static int compare(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }

static int sorted(void) {
  struct { int v[5]; int stop; } s = { { 5, 3, 4, 1, 2 }, -1 };
  int key = 4;
  qsort(s.v, 5, sizeof(int), compare);
  int *found = bsearch(&key, s.v, 5, sizeof(int), compare);
  return (int)(found - s.v) * 10 + s.v[4];
}

/* Memory that a program hands out from an array of its own. */
struct arena { size_t used; _Alignas(16) char room[256]; size_t calls; };
static void *take(struct arena *a, size_t n) {
  void *p = a->room + a->used;
  a->used += (n + 15) / 16 * 16;
  a->calls++;
  return p;
}
static int arena(void) {
  static struct arena a;
  struct node *n = take(&a, sizeof *n);
  struct first *f = take(&a, sizeof *f);
  n->id = 3; n->last = 4; f->id = 5;
  strcpy(n->name, "x");
  return n->id + container_of(n->name, struct node, name)->last + fromFirst(f->name) + (int)a.calls;
}

static int nearBits(void) {
  struct bits b = { 5, { 1, 2, 3 }, 4 };
  char *p = b.c;
  return p[0] + p[2] + b.a;
}

int run(void) {
  struct node n = { 1, "abcdefg", { { 0 }, { 0 } }, 2 };
  struct first f = { "first", 6 };
  printf("%d %d %d %d\n", endPointer(&n), fromMember(&n), fromFirst(f.name), asVoid(&f.name[0]));
  printf("%d %d %d %d\n", openEnds(), unions(), flat(), wholeObject());
  printf("%d %d %d %d %d\n", asBytes(), texts(), sorted(), arena(), nearBits());
  printf("%d %d\n", largeChunk(), wordAtStart());
  fflush(stdout);
  return 0;
}
