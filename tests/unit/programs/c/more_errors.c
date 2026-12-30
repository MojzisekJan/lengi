/* Wrong uses of functions that lengi has as C text. The argument says which one. */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
  char small[4], *line = 0;
  size_t room = 0;
  int x = 0;
  switch (argv[1][0]) {
  case 's': return sscanf("abcdef", "%s", small);
  case 'm': return sscanf("1 2", "%d %d", &x);
  case 'e': return strcoll("a", small);
  case 'l': getline(&line, &room, stdin); return 0;
  case 'w': return sscanf("1", "%Lf", (long double *)small);
  }
  return 0;
}
