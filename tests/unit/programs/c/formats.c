// Numbers and texts that are shorter or longer than 64 bytes, and copies of texts up to a length.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void) {
  printf("%63d|%-64d|%65d|\n", 1, 2, 3);
  printf("%.70f|%.0f|%070x\n", 0.1, 2.5, 255);
  printf("%8s|%-8s|%2s|%.2s|%-6.2s|%*s|\n", "text", "text", "text", "text", "text", -6, "text");
  char s[100], all[4];
  int n = snprintf(all, sizeof all, "%d", 123456);
  printf("%s %d %d\n", all, n, snprintf(s, sizeof s, "%90d", 7));
  printf("%zu %s\n", strlen(s), s + 88);
  strcpy(s, "ab");
  strcat(s, "");
  strncat(s, "cdef", 2);
  char *copy = strndup(s, 3), *whole = strdup("");
  printf("%s %s %zu %zu %zu\n", s, copy, strlen(whole), strnlen(s, 3), strnlen(s, 9));
  strncpy(s, "x", 4);
  printf("%s %d\n", s, s[3]);
  free(copy);
  free(whole);
}
