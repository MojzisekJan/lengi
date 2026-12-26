/* The search for the last slash does not stop at the start of the text. */
#include <string.h>
struct path { char kind; char text[7]; };
int run(void) {
  struct path p = { 1, "name" };
  char *end = p.text + strlen(p.text);
  int n = 0;
  while (*--end != '/' && n < 100) n++;
  return n;
}
