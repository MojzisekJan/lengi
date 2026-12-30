// A second declaration may give a function another name for the linker. In C23 the headers of glibc do that with `strtol`.
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

long number(const char *text) __asm__("atol");
extern int size(const char *text);
extern int size(const char *text) __asm__("puts");

int main(void) {
  char *end;
  const char *texts[] = {"0b101", " -0B11x", "0b", "0b2", "+0b1", "0x1f", "017", "0b", "101b"};
  for (int i = 0; i < 9; i++) {
    long value = strtol(texts[i], &end, i < 7 ? 0 : 2);
    printf("%ld %d, ", value, (int)(end - texts[i]));
  }
  unsigned long all = strtoul("0b1111", &end, 2);
  printf("\n%lu %d\n", all, *end);
  printf("%llx\n", strtoull("0b1111111111111111111111111111111111111111111111111111111111111111", 0, 0));
  printf("%lld\n", strtoll("0b11", 0, 16));
  errno = 0;
  long most = strtol("0b11111111111111111111111111111111111111111111111111111111111111111", 0, 0);
  printf("%lx %d\n", most, errno == ERANGE);
  printf("%ld %d\n", number("42"), size("a text") >= 0);
}
