#include <stdlib.h>
int run(void) {
  int *p = calloc(4, 4);
  free(p);
  free(p);
  return 0;
}
