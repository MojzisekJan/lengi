/* The array is the last one of its object, but not of the block: the next element follows. */
#include <stdlib.h>
#include <string.h>
struct row { int id; char name[4]; };
struct table { int n; struct row rows[3]; int sum; };
int run(void) {
  struct table *t = calloc(1, sizeof *t);
  strcpy(t->rows[1].name, "1234567");
  int r = t->rows[2].id;
  free(t);
  return r;
}
