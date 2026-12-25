#include <stdlib.h>
struct node { struct node *next; int value; };
int run(void) {
  struct node *n = malloc(sizeof *n);
  n->next = NULL;
  n->value = 3;
  free(n);
  return n->value;
}
