// Variable arguments and what a format or `va_arg` reads. Without an argument all calls are right, or wrong only by the
// letter of the standard. Each letter is one wrong call.
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { int a, b, c, d, e; } Five;
typedef struct { const char *name; va_list list; } Reader;
typedef enum { NONE, SOME } Choice;

static long read_all(const char *types, va_list list) {
  long r = 0;
  for (; *types; types++) switch (*types) {
    case 'i': r += va_arg(list, int); break;
    case 'u': r += va_arg(list, unsigned); break;
    case 'l': r += va_arg(list, long); break;
    case 'z': r += va_arg(list, size_t); break;
    case 'd': r += va_arg(list, double); break;
    case 'p': r += va_arg(list, void *) != 0; break;
    case 's': r += strlen(va_arg(list, char *)); break;
    case 'S': r += va_arg(list, Five).e; break;
    case 'c': r += va_arg(list, char); break;
    case 'h': r += va_arg(list, short); break;
    case 'b': r += va_arg(list, _Bool); break;
    case 'f': r += va_arg(list, float); break;
  }
  return r;
}

static long sum(const char *types, ...) {
  va_list list;
  va_start(list, types);
  long r = read_all(types, list);
  va_end(list);
  return r;
}

static long twice(const char *types, ...) {
  va_list list, again;
  va_start(list, types);
  va_arg(list, int);
  va_copy(again, list);
  long r = read_all(types + 1, list);
  r = 1000 * r + read_all(types + 1, again);
  va_end(again);
  va_end(list);
  return r;
}

static long kept(const char *types, ...) {
  Reader reader = {types};
  va_start(reader.list, types);
  long r = read_all(reader.name, reader.list);
  va_end(reader.list);
  return r;
}

static int count(const char *first, ...) {     // up to a nil pointer
  va_list list;
  int n = 0;
  va_start(list, first);
  for (const char *s = first; s; s = va_arg(list, const char *)) n++;
  va_end(list);
  return n;
}

static void show(const char *format, ...) {
  va_list list;
  va_start(list, format);
  vprintf(format, list);
  va_end(list);
}

static void show_rest(int skipped, const char *format, ...) {
  va_list list;
  va_start(list, format);
  while (skipped-- > 0) va_arg(list, int);
  vfprintf(stdout, format, list);
  va_end(list);
}

static void text(char *to, size_t size, const char *format, ...) {
  va_list list, again;
  va_start(list, format);
  va_copy(again, list);
  int n = vsnprintf(0, 0, format, list);
  if (n < (int)size) vsprintf(to, format, again);
  va_end(again);
  va_end(list);
}

static void right(void) {
  char c = 'x';
  short s = -2;
  unsigned char b = 3;
  _Bool yes = 1;
  float f = 1.5f;
  long l = 1L << 40;
  int zero = 0;
  int *p = &zero;
  struct { unsigned three : 3; long forty : 40; } bits = {5, 1L << 38};
  Five five = {1, 2, 3, 4, 5};
  char to[64];
  printf("%c %d %hd %hhu %d %.1f %d %d\n", c, c, s, b, yes, f, SOME, (Choice)NONE);
  printf("%ld %lu %lld %zu %jd %x %u\n", l, l, 1LL, sizeof l, l, -1, 7);
  printf("%d %u %c %d\n", 5L, 6UL, 65L, zero ? 1 : 2);                                  // 4 bytes of 8
  printf("%d %lx %d\n", p == (int *)(size_t)p, 0UL, bits.three);
  printf("%*d|%-*.*f|%.*s\n", 4, 7, 6, 2, 2.0, 2, "text");
  printf("%s %5.1e %g %a\n", "text", 12.5, f * 2, 1.0);
  printf("more than the format needs\n", 1, 2.5, "x");
  snprintf(to, sizeof to, "%p", (void *)0);
  snprintf(to, sizeof to, "%p", 0);
  snprintf(to, sizeof to, "%p %lx %p", (void *)p, (unsigned long)p, (size_t)p);
  sprintf(to, "%d", 8);
  fprintf(stdout, "%s %ld\n", to, (long)*p);
  printf("%ld %ld\n", sum("iulzdps", 1, 2u, 3L, sizeof(int), 5.5, p, "four"), sum("cd" + 1, f));
  printf("%ld %ld\n", sum("iSd", 1, five, 2.0), sum("Sl", *&five, 4L));
  printf("%ld %ld\n", sum("lp", p == 0 ? 1L : 2L, 0), sum("pi", (char *)0, 5L));
  printf("%ld %ld\n", twice("ild", 1, 2L, 3.0), kept("dil", 1.0, 2, 3L));
  printf("%d %d %d\n", count("a", "b", NULL), count("a", "b", "c", 0), count(NULL));
  long (*call)(const char *, ...) = sum;
  int (*print)(const char *, ...) = printf;
  print("%ld %.1f\n", call("dl", 1.5, 2L), 0.5);
  show("%d %s %.1f %ld %c\n", 1, "two", 3.0, 4L, '5');
  show_rest(2, "%.1f %s\n", 1, 2, 3.0, "four");
  text(to, sizeof to, "%ld|%d|%s", 1L, 2, "three");
  puts(to);
  printf("%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %.1f %ld\n",
         1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30,
         31, 32, 33, 34.0, 35L);
  printf("%ld\n", sum("iiiiiiiiiiiiiiiiiiiiiiiiiiiiiiiiidl", 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
                      17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34.0, 35L));
}

int main(int argc, char **argv) {
  int n = argc;
  Five five = {1, 2, 3, 4, 5};
  char to[64];
  long (*call)(const char *, ...) = sum;
  int (*print)(const char *, ...) = printf;
  if (argc == 1) {
    right();
    return 0;
  }
  switch (argv[1][0]) {
  case 'a': printf("%d\n", 1.5); break;
  case 'b': printf("%s %f\n", "x", n); break;
  case 'c': printf("%ld\n", n); break;
  case 'd': printf("%s\n", n); break;
  case 'e': printf("%p\n", n); break;
  case 'f': printf("%f\n", 1L); break;
  case 'g': printf("%.1f\n", "text"); break;
  case 'h': printf("%s\n", 2.5); break;
  case 'i': printf("%*d\n", 2.5, 1); break;
  case 'j': printf("%zu\n", 0); break;
  case 'k': printf("%-5.2llx|\n", 1u); break;
  case 'l': printf("%d\n", five); break;
  case 'm': fprintf(stderr, "%d\n", 1.5); break;
  case 'n': sprintf(to, "%d %d", 1, 1.5); break;
  case 'o': snprintf(to, sizeof to, "%ld", 1); break;
  case 'p': dprintf(1, "%f", 1); break;
  case 'q': print("%d\n", 1.5); break;
  case 'r': show("%d %d\n", 1, 2.0); break;
  case 's': show_rest(2, "%.1f %s\n", 1, 2, 3.0, 4); break;
  case 't': text(to, sizeof to, "%d %ld", 1, 2); break;
  case 'A': sum("ii", 1, 2.0); break;
  case 'B': sum("d", n); break;
  case 'C': sum("il", 1, 2); break;
  case 'D': sum("p", n); break;
  case 'E': sum("l", 0); break;
  case 'F': sum("d", "text"); break;
  case 'G': sum("p", 1.5); break;
  case 'H': sum("c", 'x'); break;
  case 'I': sum("h", (short)1); break;
  case 'J': sum("b", (_Bool)1); break;
  case 'K': sum("f", 1.5f); break;
  case 'L': sum("S", 1); break;
  case 'M': sum("l", five); break;
  case 'N': sum("S", &five); break;
  case 'O': twice("il", 1, 2); break;
  case 'P': kept("dl", 1.0, 2); break;
  case 'Q': call("il", 1, 2); break;
  case 'R': count("a", "b", "c", 1); break;
  case 'S': sum("iiiiiiiiiiiiiiiiiiiiiiiiiiiiiiiiil", 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18,
                19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34); break;
  case 'T': { int a; char s[8]; sscanf("1", "%d", &a); sscanf("1 x", "%d %s", a, s); break; }
  }
}
