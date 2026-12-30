/* Functions of cextras.nim. The argument says which ones. The compiled program gives the same output. */
#define _GNU_SOURCE
#include <errno.h>
#include <getopt.h>
#include <limits.h>
#include <locale.h>
#include <math.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <wchar.h>

static int scan(const char *text, const char *format, ...) {
  va_list list;
  va_start(list, format);
  int result = vsscanf(text, format, list);
  va_end(list);
  return result;
}

static void numbers(void) {
  static const char *texts[] = {"12", " -12x", "+7", "0x1f", "0x", "0xg", "017", "08", "-", "", "  ", "x", "99999999999999999999",
                                "-99999999999999999999", "0b11", "000000000000000000000012", "(nil)", "1 2"};
  static const char *formats[] = {"%d%n", "%i%n", "%u%n", "%o%n", "%x%n", "%2d%n", "%3i%n", "%1i%n", "%*d%n"};
  for (int f = 0; f < 9; f++) {
    for (int t = 0; t < 18; t++) {
      int x = 5, n = -1;
      errno = 0;
      int r = f == 8 ? scan(texts[t], formats[f], &n) : scan(texts[t], formats[f], &x, &n);
      printf("%d/%d/%d%s ", r, x, n, errno ? "!" : "");
    }
    printf("\n");
  }
  signed char c = 1; short s = 1; long l = 1; long long q = 1; size_t z = 1; void *p = &c;
  int r = scan("300 70000 -5000000000 5000000000 123 0x10", "%hhd %hd %ld %lld %zu %p", &c, &s, &l, &q, &z, &p);
  printf("%d %d %d %ld %lld %zu %p\n", r, c, s, l, q, z, p);
}

static void reals(void) {
  static const char *texts[] = {"1.5", "-.5e1", "1e", "1e+", "1e+x", ".", "-", "inf", "INFINITY", "infi", "nan", "na", "0x1.8p1", "0x", "1.2.3",
                                "1e400", "1e-400", "5.", "e5", "00.10e-01z", "0x.p1"};
  for (int t = 0; t < 21; t++) {
    double d = 9; float f = 9; int n = -1, m = -1;
    errno = 0;
    int a = scan(texts[t], "%lf%n", &d, &n);
    int why = errno;
    int b = scan(texts[t], "%4g%n", &f, &m);
    printf("%d/%g/%d/%d %d/%g/%d\n", a, d, n, why == ERANGE, b, f, m);
  }
}

static void texts(void) {
  char a[40] = "-", b[40] = "-", c[4] = "-";
  char *own = 0;
  int x = 0, r;
  unsigned u = 0;
  r = scan("one two", "%s%s", a, b); printf("%d %s %s\n", r, a, b);
  r = scan("abcdef", "%3s%2c", a, b); b[2] = 0; printf("%d %s %s\n", r, a, b);
  r = scan("key = value", "%[a-z] = %[^\n]", a, b); printf("%d %s %s\n", r, a, b);
  r = scan("]]x-9", "%[]x]%[-0-9]", a, b); printf("%d %s %s\n", r, a, b);
  r = scan("a-b", "%[a-]%s", a, b); printf("%d %s %s\n", r, a, b);
  r = scan("5%  7", "%d%% %d", &x, &r); printf("%d %d\n", r, x);
  r = scan("12:34", "%d:%d:%d", &x, &r, &r); printf("%d %d\n", r, x);
  r = scan("abc", "%[0-9]", a); printf("%d\n", r);
  r = scan("abc", "abc%d", &x); printf("%d\n", r);
  r = scan("ab", "%3c", c); printf("%d %.2s\n", r, c);
#ifdef __linux__
  r = scan("7 rest", "%*d %ms", &own); printf("%d %s\n", r, own); free(own);
#endif
  r = scan("abc 1", "%*s%d", &x); printf("%d %d\n", r, x);
  r = scan("1,2", "%d , %d", &x, &r); printf("%d %d\n", r, x);
  r = sscanf("8 0x9", "%d%x", &x, &u); printf("%d %d %u\n", r, x, u);
}

static void files(void) {
  FILE *f = tmpfile();
  char *line = 0, word[8];
  size_t room = 0;
  long n;
  int x, y;
  for (int i = 0; i < 300; i++) fputc('a' + i % 26, f);
  fputs("\nsecond\n12 13\n14;15;last", f);
  rewind(f);
  n = getline(&line, &room, f); printf("%ld %zu %d\n", n, strlen(line), room > 301);
  n = getline(&line, &room, f); printf("%ld %s", n, line);
  n = fscanf(f, "%d %d", &x, &y); printf("%ld %d %d %d\n", n, x, y, fgetc(f));
  n = getdelim(&line, &room, ';', f); printf("%ld %s\n", n, line);
  n = fscanf(f, "%d%*c", &x); printf("%ld %d\n", n, x);
  n = fscanf(f, "%7s", word); printf("%ld %s %d\n", n, word, feof(f) != 0);
  n = getline(&line, &room, f); printf("%ld\n", n);
  n = fscanf(f, "%7s", word); printf("%ld\n", n);
  errno = 0;
  n = getline(0, &room, f); printf("%ld %d\n", n, errno == EINVAL);
  free(line);
  setbuf(f, 0);
  fclose(f);
}

static void input(void) {
  int c = getchar(), x = 0;
  printf("%c", c);
  while ((c = getchar()) != '\n') printf("%c", c);
  int r = scanf("%d", &x);
  printf(" %d %d ", r, x);
  r = scanf("%d", &x);
  printf("%d ", r);
  while ((c = getchar()) != EOF) putchar(c);
  printf("%d\n", getchar());
}

static void options(void) {
  static int flag;
  static const struct option all[] = {{"verbose", no_argument, &flag, 7}, {"file", required_argument, 0, 'f'},
                                      {"level", optional_argument, 0, 'l'}, {"left", no_argument, 0, 'L'}, {0, 0, 0, 0}};
  static char *lines[][9] = {
    {"p", "-a", "x", "-b", "2", "y", "-c3", "-c", "z"}, {"p", "-abfoo", "--", "-a", "q"}, {"p", "-x", "-b"},
    {"p", "one", "--verbose", "--file=f", "two", "--file", "g", "--level", "--level=4"},
    {"p", "--fi", "h", "--le", "--no", "--verbose=1", "--file"}, {"p", "-W", "file=k", "-", "-a"}};
  static const int counts[] = {9, 5, 3, 9, 7, 5};
  for (int way = 0; way < 6; way++)
    for (int k = 0; k < 6; k++) {
      char *arguments[10] = {0};
      int c, at = -1;
      memcpy(arguments, lines[k], counts[k] * sizeof(char *));
      optind = way == 1 ? 0 : 1;
      if (way == 1 || k == 0) optind = 0;
      opterr = k != 1;
      flag = 0;
      const char *letters = way == 2 ? "+ab:c::" : way == 3 ? "-ab:c::" : way == 4 ? ":ab:c::W;" : "ab:c::";
      while ((c = way == 0 ? getopt(counts[k], arguments, letters)
                 : way == 5 ? getopt_long_only(counts[k], arguments, letters, all, &at)
                 : getopt_long(counts[k], arguments, letters, all, &at)) != -1) {
        printf("%d", c);
        if (optarg) printf("=%s", optarg);
        printf("/%d/%d/%d ", optind, c == '?' ? optopt : 0, at);
      }
      printf("| %d %d", optind, flag);
      for (int i = 0; i < counts[k]; i++) printf(" %s", arguments[i]);
      printf("\n");
      fflush(stdout);
    }
}

static void math(void) {
  static const double all[] = {0, -0.0, 0.5, 1.5, 2.5, -0.5, -2.5, 1e10, -3.7, 1e300, 5e-324, INFINITY, -INFINITY, NAN, 0.49999999999999994, 1e19};
  for (int i = 0; i < 16; i++) {
    volatile double x = all[i];
    volatile float y = x;
    int p = 0;
    float whole;
    printf("%ld %lld %ld %lld %ld %ld ", lround(x), llround(x), lrint(x), llrint(x), lroundf(y), lrintf(y));
    printf("%g %d", logb(x), ilogb(x));
    errno = 0; volatile int z = ilogb(x); printf(" %d", errno);
    errno = 0; volatile double u = logb(x); printf(" %d", errno);
    errno = 0; u = scalbn(x, 2000); printf(" %g %d", u, errno);
    errno = 0; u = scalbnf(y, 100); printf(" %g %d", u, errno);
    float part = frexpf(y, &p), rest = modff(y, &whole);
    printf(" %g %d %g %g", part, x - x == 0 ? p : 0, rest, whole);
    printf(" %d %d %d %d\n", fpclassify(x), fpclassify(y), isnormal(x), signbit(x) != 0);
  }
  printf("%g %g %g\n", difftime(5, 7), difftime(LONG_MAX, LONG_MIN), ldexpf(1.5f, 3));
}

static void wide(void) {
  wchar_t w[8] = {9, 9, 9, 9, 9, 9, 9, 9};
  char s[8] = "zzzzzzz";
  mbstate_t state = {0};
  size_t n = mbstowcs(w, "abc", 8);
  printf("%zu %zu ", n, wcslen(w));
  n = mbstowcs(w, "xyz", 2);
  printf("%zu %zu %zu ", mbstowcs(0, "abcd", 0), n, wcslen(w));
  printf("%zu %s ", wcstombs(s, L"hey", 8), s);
  printf("%zu\n", wcstombs(0, L"hello", 0));
  errno = 0; n = mbstowcs(w, "a\xc3\xa9", 8); printf("%zd %d ", (ssize_t)n, errno);
  errno = 0; n = mbrtowc(w, "\xff", 1, &state); printf("%zd %d ", (ssize_t)n, errno);
  errno = 0; n = wcstombs(s, L"a\u017e", 8); printf("%zd %d ", (ssize_t)n, errno);
  errno = 0; n = wcrtomb(s, 200, &state); printf("%zd %d\n", (ssize_t)n, errno);
  printf("%d %d %d ", mbtowc(w, "q", 1), mbtowc(w, "", 1), mbtowc(0, 0, 0));
  int size = wctomb(s, L'r');
  printf("%d %d %d ", size, s[0], wctomb(0, 0));
  printf("%zd %zd %zd %zd %d\n", mbrtowc(w, "k", 0, &state), mbrtowc(w, "k", 3, &state), mbrtowc(w, "", 1, &state),
         mbrtowc(0, 0, 0, &state), (int)MB_CUR_MAX);
}

static void times(void) {
  time_t when = 1000000000;
  struct tm t = {0};
  char text[64];
  setenv("TZ", "UTC", 1);
  tzset();
  printf("%s%s", ctime(&when), ctime_r(&when, text));
  t.tm_mday = 3; t.tm_year = 126; t.tm_wday = 9; t.tm_mon = -1;
  printf("%s", asctime(&t));
  t.tm_year = 8100; t.tm_mday = -100;
  errno = 0;
  char *p = asctime_r(&t, text); printf("%d %d %s", p == 0, errno, asctime(&t));
  t.tm_year = INT_MAX; t.tm_mday = 1;
  errno = 0;
  p = asctime(&t); printf("%d %d\n", p == 0, errno);
}

static void strings(void) {
  char text[] = "a,b;;c", *rest = text, *part, room[10];
  while ((part = strsep(&rest, ",;")) != 0) printf("[%s]", part);
  printf(" %s %d %s", strcasestr("Hello World", "WORLD"), strcasestr("abc", "x") == 0, strcasestr("abc", ""));
#ifdef __linux__
  printf(" %s %d", (char *)memrchr("abcabc", 'b', 6), memrchr("abc", 'z', 3) == 0);
#endif
  memset(room, '.', 10);
  char *end = stpncpy(room, "abc", 6); printf(" %d %d%c", (int)(end - room), room[5], room[6]);
  end = stpncpy(room, "abcdef", 3); printf(" %d %d", (int)(end - room), room[3]);
  printf(" %d %d", strcoll("a", "b") < 0, strcoll("b", "b"));
  size_t n = strxfrm(room, "hello", 10); printf(" %zu %s %zu\n", n, room, strxfrm(0, "hello", 0));
}

static void blocks(void) {
  char *text;
  int n = asprintf(&text, "%d-%s", 42, "x"); printf("%d %s ", n, text);
  free(text);
#ifdef __linux__
  int *p = reallocarray(0, 4, sizeof *p); p[3] = 1; p = reallocarray(p, 8, sizeof *p); printf("%d ", p[3]);
  errno = 0;
  void *q = reallocarray(p, (size_t)-1 / 2, 4); printf("%d %d\n", q == 0, errno == ENOMEM);
  free(p);
#endif
}

static void programs(void) {
  char line[64];
  FILE *f = popen("echo one; echo two; exit 3", "r");
  while (fgets(line, sizeof line, f)) printf("%s", line);
  int status = pclose(f);
  printf("%d %d\n", WIFEXITED(status), WEXITSTATUS(status));
  fflush(stdout);
  f = popen("tr a-z A-Z", "w");
#ifdef __APPLE__
  FILE *g = popen("cat", "w");
#else
  FILE *g = popen("cat", "we");
#endif
  fputs("text\n", f);
  printf("%d", pclose(f)); printf("%d\n", pclose(g));
  errno = 0;
  f = popen("true", "x"); printf("%d %d\n", f == 0, errno == EINVAL);
  printf("%d\n", pclose(tmpfile()));
}

static void locales(void) {
  struct lconv *l = localeconv();
  printf("%s ", setlocale(LC_ALL, "C"));      // the text may change with the next call
  printf("%s ", setlocale(LC_CTYPE, "POSIX"));
  printf("%s ", setlocale(LC_ALL, 0));
  errno = 0;
  char *other = setlocale(LC_ALL, "xx_YY");
  printf("%d %d ", other == 0, errno);
  setenv("LC_ALL", "C", 1);
  printf("%s ", setlocale(LC_ALL, ""));
  errno = 0;
  printf("%d ", setlocale(77, "C") == 0);
  printf("%s[%s][%s] %d %d\n", l->decimal_point, l->thousands_sep, l->negative_sign, l->frac_digits == CHAR_MAX, l->int_n_sign_posn == CHAR_MAX);
}

static void randoms(void) {
  unsigned state = 5;
  srandom(42);
  long first = random();
  printf("%ld %ld ", first, random());
  int a = rand_r(&state), b = rand_r(&state);
  printf("%d %d %u\n", a, b, state);
}

static void messages(void) {
  errno = ENOENT;
  perror("open");
  errno = EINVAL;
  perror("");
  perror(0);
}

int main(int argc, char **argv) {
  switch (argv[1][0]) {
  case 'n': numbers(); break;
  case 'r': reals(); break;
  case 't': texts(); break;
  case 'f': files(); break;
  case 'i': input(); break;
  case 'o': options(); break;
  case 'm': math(); break;
  case 'w': wide(); break;
  case 'c': times(); break;
  case 's': strings(); break;
  case 'b': blocks(); break;
  case 'p': programs(); break;
  case 'l': locales(); break;
  case 'a': randoms(); break;
  case 'e': messages(); break;
  case 'x': _Exit(9);
  }
  return 0;
}
