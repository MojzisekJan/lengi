/* The element behind the last one of an array of structs, in an outer struct. */
struct point { int x, y; };
struct shape { struct point p[2]; int used; int color; };
static int total(struct point *p, int n) {
  int s = 0;
  for (int i = 0; i <= n; i++) {
    struct point *q = &p[i];
    s += q->y;
    s += q->x;
  }
  return s;
}
int run(void) {
  struct shape s = { { { 1, 2 }, { 3, 4 } }, 2, 7 };
  return total(s.p, s.used);
}
