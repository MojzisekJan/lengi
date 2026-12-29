// fclose of the three streams. With an argument one is used behind it.
#include <stdio.h>
#include <unistd.h>

int main(int argc, char **argv) {
  char last = argc > 1 ? argv[1][0] : 0;
  printf("%d ", fclose(stdin));
  printf("%d\n", isatty(0));
  if (last == 'i') fgetc(stdin);
  if (last == 'e') fclose(stderr), fputs("lost", stderr);
  if (last == 'o') fclose(stdout), fputs("lost", stdout);
  if (last == 't') fclose(stdin);
  int closed = fclose(stdout);
  printf("nobody sees this\n");
  fprintf(stderr, "closed %d\n", closed);
  return fclose(stderr);
}
