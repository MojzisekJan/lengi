/* Bit fields: neighbours in one byte, and the alignment of their struct. An argument chooses an error. */
#include <stdio.h>
#include <stdlib.h>
struct Pair { unsigned known : 4, other : 4, full : 8; };
struct Late { int first; int field : 20; };
struct __attribute__((packed)) Outer { char tag; struct Late in; int loose : 20; };

int main(int argc, char **argv) {
  char kind = argc > 1 ? argv[1][0] : ' ';
  int unset;
  struct Pair to;
  to.known = 3;
  to.other = unset;       /* `known` keeps its value */
  int before = to.known;
  to.known = 1;
  printf("%d %d\n", before, to.known);
  char *b = calloc(1, 32);
  struct Late *late = (struct Late *)(b + 4);
  late->field = 5;
  struct Outer *outer = (struct Outer *)(b + 16);
  outer->in.field = 9;    /* a field of a packed struct may lie anywhere */
  outer->loose = 7;
  outer->tag = 2;
  printf("%d %d %d %d\n", late->field, outer->in.field, outer->loose, outer->tag);
  fflush(stdout);
  if (kind == 'u') {
    to.full = 1;
    to.full = unset;
    if (to.full == 1) puts("set");
  }
  struct Late *wrong = (struct Late *)(b + 1);
  if (kind == 'r') printf("%d\n", wrong->field);
  if (kind == 'w') wrong->field = 1;
  free(b);
}
