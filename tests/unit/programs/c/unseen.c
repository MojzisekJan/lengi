/* Writes that the C library or the system makes for a wrong argument. The argument says which one, 'd' is allowed. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __linux__
#include <sys/eventfd.h>
#include <unistd.h>
#endif

int main(int argc, char **argv) {
  char text[16] = "abc";
  switch (argv[1][0]) {
#ifdef __linux__
  case 'a': { int *small = malloc(4); if (read(eventfd(5, 0), small, 8) != 8) puts("no"); break; }
#endif
  case 'b': sprintf(text, "%sX", text); break;
  case 'c': snprintf(text + 2, 8, text); break;
  case 'd': sprintf(text + 4, "%s", text); printf("%s ", text + 4); sprintf(text + 2, "%.2s", text); puts(text); break;
  }
  return 0;
}
