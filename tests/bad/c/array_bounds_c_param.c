/* The called function gets one element more than there is. */
static int sum(const int *p, int n) {
  int s = 0;
  while (n-- > 0) s += *p++;
  return s;
}
struct box { int id; int v[3]; int count; };
int run(void) {
  struct box b = { 1, { 1, 2, 3 }, 4 };
  return sum(b.v, b.count);
}
