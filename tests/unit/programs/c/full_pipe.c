/* Fills the pipe behind stderr without waiting and then makes an error. */
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int main(void) {
  static char text[65536];
  memset(text, 'x', sizeof text);
  fcntl(2, F_SETFL, fcntl(2, F_GETFL) | O_NONBLOCK);
  while (write(2, text, sizeof text) > 0) {}
  char *p = malloc(4);
  free(p);
  return p[0];
}
