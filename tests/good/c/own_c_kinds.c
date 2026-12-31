#include <stdarg.h>
#include <stdio.h>
#include <string.h>
struct pair { double x; int y[3]; };

double add(const char *types, ...) {
  va_list list, again;
  double r = 0;
  va_start(list, types);
  va_copy(again, list);
  for (const char *t = types; *t; t++) {
    if (*t == 'i') r += va_arg(list, int);
    else if (*t == 'l') r += va_arg(list, long);
    else if (*t == 'd') r += va_arg(list, double);
    else if (*t == 's') r += strlen(va_arg(list, const char *));
    else if (*t == 'S') r += va_arg(list, struct pair).y[2];
  }
  if (*types == 'i') r += 1000 * va_arg(again, int);
  va_end(again);
  va_end(list);
  return r;
}

void format_to(char *to, unsigned long size, const char *format, ...) {
  va_list list;
  va_start(list, format);
  vsnprintf(to, size, format, list);
  va_end(list);
}

double all_kinds(void) {
  struct pair p = {1.5, {1, 2, 3}};
  char c = 'a';
  float f = 0.25f;
  return add("iSdl", c, p, f, 1L << 33) + add("ii", 7L, 8UL) + add("l", (long)strlen("abc"));
}
