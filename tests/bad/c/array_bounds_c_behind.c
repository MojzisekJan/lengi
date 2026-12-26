/* A pointer that walks beyond the first of two arrays. */
struct pair { short a[3]; short b[3]; };
int run(void) {
  struct pair p = { { 1, 2, 3 }, { 4, 5, 6 } };
  short *q = p.a;
  int s = 0;
  while (*q != 5) s += *q++;
  return s;
}
