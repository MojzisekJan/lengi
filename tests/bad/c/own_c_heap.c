#include <stdlib.h>
#include <string.h>
int run(void) {
  char *copy = malloc(strlen("hello"));
  strcpy(copy, "hello");
  int n = copy[0];
  free(copy);
  return n;
}
