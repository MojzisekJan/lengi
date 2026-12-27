/* As old.c, but an empty field is not counted. */
#include <stdio.h>

int main(void) {
  char s[4096];
  size_t len = fread(s, 1, sizeof s, stdin);
  int fields = 1;
  for (size_t i = 0; i < len; i++)
    if (s[i] == ',' && (i == 0 || s[i - 1] != ',')) fields++;
  printf("%d\n", fields);
  return 0;
}
