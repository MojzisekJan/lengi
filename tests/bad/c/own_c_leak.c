#include <stdlib.h>
int run(void) {
  char *p = malloc(10);
  p[0] = 1;
  return p[0];
}
