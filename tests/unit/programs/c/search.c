// memchr with a size that is larger than the text. It stops at the character, else it goes on until the end of the block.
#include <stdint.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
  const char *text = "abcxdef";
  const char *found = memchr(text, 'x', SIZE_MAX);
  const char *zero = memchr(text, 0, (size_t)1 << 63);
  printf("%d %d %d\n", (int)(found - text), (int)(zero - text), memchr(text, 'x', 3) == 0);
  if (argc > 1) memchr(text, 'y', SIZE_MAX);
}
