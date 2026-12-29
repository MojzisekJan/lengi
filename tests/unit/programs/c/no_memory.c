/* Ends with a code that a shell also shows for a signal. */
#include <stdlib.h>
int main(void) {
  char *p = malloc(10);
  if (!p) return 255;
  free(p);
  return 0;
}
