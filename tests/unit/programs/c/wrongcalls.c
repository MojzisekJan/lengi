// One wrong call or operation for each letter.
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void unset(void) { va_list list; vprintf("%d\n", list); }
static void empty(void) { va_list list; memset(&list, 0, sizeof list); vprintf("%d\n", list); }

int main(int argc, char **argv) {
  __int128 wide = argc;
  switch (argv[1][0]) {
  case 'a': wide <<= 126 + argc; break;
  case 'b': wide /= argc - 2; break;
  case 'c': unset(); break;
  case 'd': empty(); break;
  case 'e': free(aligned_alloc(3, 9)); break;
  case 'f': fclose(malloc(300)); break;
  }
  return (int)wide;
}
