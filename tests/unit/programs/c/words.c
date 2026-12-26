#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "add.h"
static int table[4] = {1, 2, 3};
int main(int argc, char **argv) {
  char *s = malloc(16);
  strcpy(s, "hello");
  for (int i = 1; i < argc; i++) printf("%s ", argv[i]);
  printf("%s %d %s\n", s, add(table[1], table[3]) + EXTRA, (char *)memmem(s, 5, "ll", 2));
  free(s);
  return 3;
}
