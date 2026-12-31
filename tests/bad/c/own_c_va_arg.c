#include <stdarg.h>
static long next(va_list *list) { return va_arg(*list, long); }
static long sum(int n, ...) {
  va_list list;
  long total = 0;
  va_start(list, n);
  for (int i = 0; i < n; i++)
    total += next(&list);
  va_end(list);
  return total;
}
long run(void) { return sum(3, 1L, 2, 3L); }
