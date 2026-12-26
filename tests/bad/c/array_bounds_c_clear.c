/* The size is that of another array. */
#include <stdlib.h>
#include <string.h>
struct state { unsigned char key[16]; unsigned char iv[8]; int rounds; int left; };
int run(void) {
  struct state *s = malloc(sizeof *s);
  s->rounds = 10;
  memset(s->iv, 0, sizeof s->key - 4);
  int r = s->rounds;
  free(s);
  return r;
}
