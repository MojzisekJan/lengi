// The functions for wide texts, `intmax_t` and a locale. Those of C23 have names of their own and know the prefix `0b`.
#if __STDC_VERSION__ > 201710L
#define _GNU_SOURCE       // for `strtol_l`. In C17 it would give the functions of C23 too
#else
#define _DEFAULT_SOURCE
#endif
#include <errno.h>
#include <inttypes.h>
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>

#ifndef _GNU_SOURCE
extern long strtol_l(const char *, char **, int, locale_t);
extern unsigned long strtoul_l(const char *, char **, int, locale_t);
#endif

static const struct { const char *text; const wchar_t *wide; int base; } list[] = {
#define BOTH(text, base) {text, L##text, base}
  BOTH("0b101", 0), BOTH(" -0B11x", 0), BOTH("0b", 0), BOTH("0b2", 2), BOTH("0b1", 16),
  BOTH("0x1fz", 0), BOTH("0xg", 16),
  BOTH("\t+017", 0), BOTH("12", 1), BOTH("zZ", 36), BOTH("", 10), BOTH(" -", 10), BOTH("9223372036854775807", 10),
  BOTH("9223372036854775808", 10), BOTH("-9223372036854775808", 10), BOTH("-9223372036854775809", 10),
  BOTH("18446744073709551615", 10), BOTH("18446744073709551616a", 10), BOTH("0b102", 2),
};

int main(void) {
  locale_t c = newlocale(LC_ALL_MASK, "C", 0);
  for (unsigned i = 0; i < sizeof list / sizeof *list; i++) {
    int base = list[i].base;
    long value[7], length[7], error[7];
    char *end;
    wchar_t *stop;
#define NARROW(n, call) \
    end = (char *)list[i].text + 1; errno = 0; value[n] = (long)call; error[n] = errno; length[n] = end - list[i].text;
#define WIDE(n, call) \
    stop = (wchar_t *)list[i].wide + 1; errno = 0; value[n] = (long)call; error[n] = errno; \
    length[n] = stop - list[i].wide;
    NARROW(0, strtoimax(list[i].text, &end, base))
    NARROW(1, strtoumax(list[i].text, &end, base))
    NARROW(2, strtol_l(list[i].text, &end, base, c))
    WIDE(3, wcstol(list[i].wide, &stop, base))
    WIDE(4, wcstoull(list[i].wide, &stop, base))
    WIDE(5, wcstoimax(list[i].wide, &stop, base))
    WIDE(6, wcstoumax(list[i].wide, &stop, base))
    for (int k = 2; k < 7; k++) {       // the first one is signed, the second one is not
      int like = k == 4 || k == 6;
      if (value[k] != value[like] || length[k] != length[like] || error[k] != error[like]) printf("%d differs ", k);
    }
    for (int k = 0; k < 2; k++) printf("%ld/%ld/%ld%c", value[k], length[k], error[k], k ? '\n' : ' ');
  }
  printf("%ld %lu %lld\n", wcstol(L"7", 0, 10), strtoul_l("8", 0, 10, c), wcstoll(L"-9", 0, 10));
  freelocale(c);
}
