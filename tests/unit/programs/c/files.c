// A character that is put back, offsets of files, the terminal, and a library that does not exist.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
int main(int count, char **args) {
  FILE *f = fopen(args[1], "r");
  int c = fgetc(f);
  printf("%d ", ungetc(c, f) == c);
  printf("%d ", fgetc(f) == c);
  fseeko(f, 5, SEEK_SET);
  printf("%ld %d ", (long)ftello(f), ungetc(EOF, f));
  fclose(f);
  printf("%s %d\n", ctermid(0), dlopen("libnobody_has_this.so", RTLD_NOW) == 0);
  dlopen("libresolv.so.2", RTLD_NOW);
}
