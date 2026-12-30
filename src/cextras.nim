## More functions of the C library in C, as in `clibrary.nim`: reading with formats, options, wide characters and others
## that fewer programs use. lengi reads this text when a program needs the first of them.
##
## A name without a definition, such as `scanf_with_wide_text`, becomes a report that this is not supported.

const
  LockSign = when defined(macosx): "850045863" else: "0"    ## `PTHREAD_MUTEX_INITIALIZER` begins with it
  ErrnoPlace = when defined(macosx): "__error" else: "__errno_location"

  LongDouble = when defined(macosx): "is_long = 1;" else: "scanf_with_long_double();"      ## it has 8 bytes on macOS

  # `is_bsd` is for what the library of macOS does in another way. The variables are only there for the program. A number that `scanf` skips sets no `errno` there.
  SystemText = when defined(macosx): """
static const int is_bsd = 1;
int optreset, __mb_cur_max = 1;
static const char bad_letter[] = "%s: invalid option -- %c\n";
static const char no_argument[] = "%s: option requires an argument -- %c\n";
static const char bad_name[] = "%s: unrecognized option `%s%s'\n";
static const char other_argument[] = "%s: option `%s%.*s' doesn't allow an argument\n";
static const char no_long_argument[] = "%s: option `%s%.*s' requires an argument\n";
static const char unclear_name[] = "%s: option `%s%.*s' is ambiguous";
static const char unclear_choice[] = "";
""" else: """
static const int is_bsd = 0;
static int optreset;
static const char bad_letter[] = "%s: invalid option -- '%c'\n";
static const char no_argument[] = "%s: option requires an argument -- '%c'\n";
static const char bad_name[] = "%s: unrecognized option '%s%s'\n";
static const char other_argument[] = "%s: option '%s%.*s' doesn't allow an argument\n";
static const char no_long_argument[] = "%s: option '%s%.*s' requires an argument\n";
static const char unclear_name[] = "%s: option '%s%.*s' is ambiguous; possibilities:";
static const char unclear_choice[] = " '%s%s'";
"""

  # The largest category, that for all of them, and the names of the first ones.
  Categories = when defined(macosx): """
static const int last_category = 6, all_categories = 0;
static const char *const category_names[] = {
  "", "LC_COLLATE", "LC_CTYPE", "LC_MONETARY", "LC_NUMERIC", "LC_TIME", "LC_MESSAGES"};
""" else: """
static const int last_category = 12, all_categories = 6;
static const char *const category_names[] = {
  "LC_CTYPE", "LC_NUMERIC", "LC_TIME", "LC_COLLATE", "LC_MONETARY", "LC_MESSAGES", ""};
"""

  # A byte above 127 in the C locale.
  OwnText = when defined(macosx): "" else: "    if (*format == 'm') { is_owned = 1; format++; }"      ## `%ms`
  HighByte = when defined(macosx): "return c;" else: "*" & ErrnoPlace & "() = 84; return -1;"
  WideLimit = when defined(macosx): "255" else: "127"
  BadWide = when defined(macosx): "92" else: "84"      ## `EILSEQ`

const ExtraFunctions* = [
  "getchar", "perror", "setbuf", "getdelim", "getline", "vfscanf", "vscanf", "vsscanf", "fscanf", "scanf", "sscanf",
  "__isoc23_vfscanf", "__isoc23_vscanf", "__isoc23_vsscanf", "__isoc23_fscanf", "__isoc23_scanf", "__isoc23_sscanf",
  "vasprintf", "asprintf", "reallocarray", "tmpfile", "popen", "pclose", "getopt", "getopt_long", "getopt_long_only",
  "strsep", "strcasestr", "memrchr", "stpncpy", "strcoll", "strxfrm", "lround", "lrint", "lroundf", "lrintf", "llround",
  "llrint", "llroundf", "llrintf", "scalbn", "scalbln", "ldexpf", "scalbnf", "frexpf", "modff", "logb", "logbf",
  "ilogb", "ilogbf", "difftime", "asctime_r", "asctime", "ctime", "ctime_r", "setlocale", "localeconv", "wcslen",
  "mbrtowc", "mbtowc", "mblen", "wcrtomb", "wctomb", "mbstowcs", "wcstombs",
  "newlocale", "duplocale", "freelocale", "strtoimax", "strtoumax", "strtol_l", "strtoll_l", "strtoul_l",
  "strtoull_l", "wcstol", "wcstoll", "wcstoimax", "wcstoul", "wcstoull", "wcstoumax", "wcstol_l", "wcstoll_l",
  "wcstoul_l", "wcstoull_l", "__isoc23_strtoimax", "__isoc23_strtoumax", "__isoc23_strtol_l", "__isoc23_strtoll_l",
  "__isoc23_strtoul_l", "__isoc23_strtoull_l", "__isoc23_wcstol", "__isoc23_wcstoll", "__isoc23_wcstoimax",
  "__isoc23_wcstoul", "__isoc23_wcstoull", "__isoc23_wcstoumax", "__isoc23_wcstol_l", "__isoc23_wcstoll_l",
  "__isoc23_wcstoul_l", "__isoc23_wcstoull_l",
  "__ctype_get_mb_cur_max", "___mb_cur_max"]

const ExtraVariables* = when defined(macosx): ["optarg", "optind", "opterr", "optopt", "optreset", "__mb_cur_max"]
                        else: ["optarg", "optind", "opterr", "optopt"]

const ExtraText* = SystemText & """
typedef unsigned long size_t;
typedef struct _IO_FILE FILE;
typedef __builtin_va_list va_list;
extern FILE *stdin, *stdout, *stderr;
extern char **environ;
int *""" & ErrnoPlace & """(void);
void *malloc(size_t);
void *realloc(void *, size_t);
void free(void *);
void *memcpy(void *, const void *, size_t);
size_t strspn(const char *, const char *);
void *memchr(const void *, int, size_t);
size_t strlen(const char *);
size_t strnlen(const char *, size_t);
size_t strcspn(const char *, const char *);
int strcmp(const char *, const char *);
int strncmp(const char *, const char *, size_t);
char *strchr(const char *, int);
char *strerror(int);
char *getenv(const char *);
int isspace(int);
int isdigit(int);
int isxdigit(int);
int isalnum(int);
int tolower(int);
long strtol(const char *, char **, int);
unsigned long strtoul(const char *, char **, int);
long __isoc23_strtol(const char *, char **, int);
unsigned long __isoc23_strtoul(const char *, char **, int);
double strtod(const char *, char **);
float strtof(const char *, char **);
int fgetc(FILE *);
int ungetc(int, FILE *);
int fclose(FILE *);
int fileno(FILE *);
FILE *fdopen(int, const char *);
int setvbuf(FILE *, char *, int, size_t);
int fprintf(FILE *, const char *, ...);
int vsnprintf(char *, size_t, const char *, va_list);
int pthread_mutex_lock(void *);
int pthread_mutex_unlock(void *);

int getchar(void) { return fgetc(stdin); }

void perror(const char *text) {
  const char *reason = strerror(*""" & ErrnoPlace & """());
  if (text && *text) fprintf(stderr, "%s: %s\n", text, reason);
  else fprintf(stderr, "%s\n", reason);
}

void setbuf(FILE *file, char *buffer) { setvbuf(file, buffer, buffer ? 0 : 2, 8192); }

long getdelim(char **line, size_t *room, int end, FILE *file) {
  size_t used = 0;
  int c;
  if (!line || !room) {
    *""" & ErrnoPlace & """() = 22;
    return -1;
  }
  if (!*line || *room == 0) {
    char *first = malloc(120);
    if (!first) return -1;
    *line = first;
    *room = 120;
  }
  while ((c = fgetc(file)) != -1) {
    if (used + 2 > *room) {
      char *longer = realloc(*line, *room * 2);
      if (!longer) return -1;
      *line = longer;
      *room *= 2;
    }
    (*line)[used++] = c;
    if (c == end) break;
  }
  if (used == 0) return -1;
  (*line)[used] = 0;
  return used;
}

long getline(char **line, size_t *room, FILE *file) { return getdelim(line, room, '\n', file); }

struct lengi_source {
  const char *text;
  FILE *file;
  long count;
  int has_binary;
};

static int lengi_next(struct lengi_source *s) {
  int c;
  if (s->file) c = fgetc(s->file);
  else c = *s->text ? (unsigned char)*s->text++ : -1;
  if (c != -1) s->count++;
  return c;
}

static void lengi_back(struct lengi_source *s, int c) {
  if (c == -1) return;
  s->count--;
  if (s->file) ungetc(c, s->file);
  else s->text--;
}

static int lengi_after_space(struct lengi_source *s) {
  int c;
  do c = lengi_next(s); while (c != -1 && isspace(c));
  return c;
}

static void lengi_put_integer(void *to, int size, long value) {
  if (size == 1) *(char *)to = value;
  else if (size == 2) *(short *)to = value;
  else if (size == 4) *(int *)to = value;
  else *(long *)to = value;
}

static int lengi_is_in(const char *set, const char *end, int c) {
  while (set < end) {
    if (set + 2 < end && set[1] == '-' && (unsigned char)set[0] <= (unsigned char)set[2]) {
      if (c >= (unsigned char)set[0] && c <= (unsigned char)set[2]) return 1;
      set += 3;
    } else if ((unsigned char)*set++ == c) return 1;
  }
  return 0;
}

struct lengi_text {
  char *place, **owner;
  size_t used, room;
};

static int lengi_add(struct lengi_text *t, int c) {
  if (!t->place) return 1;
  if (t->used == t->room) {
    char *longer = realloc(t->place, t->room * 2);
    if (!longer) return 0;
    t->place = *t->owner = longer;
    t->room *= 2;
  }
  t->place[t->used++] = c;
  return 1;
}

void scanf_with_wide_text(void);
void scanf_with_numbered_arguments(void);
void scanf_with_long_double(void);
void scanf_with_a_number_of_more_than_1000_characters(void);

static void lengi_collect(char *number, int *used, int c) {
  if (*used >= 1000) scanf_with_a_number_of_more_than_1000_characters();
  number[(*used)++] = c;
}

static int lengi_scan_word(struct lengi_source *s, int *c, int *width, char *number, int *used, const char *word) {
  for (; *word; word++) {
    if (*width == 0 || *c == -1 || tolower(*c) != *word) return 0;
    lengi_collect(number, used, *c);
    --*width;
    *c = *width ? lengi_next(s) : -1;
  }
  return 1;
}

static int lengi_bsd_float(struct lengi_source *s, int c, int width, char *number) {
  int used = 0, valid = 0, start = 0, kind = 0, is_hex = 0, digits = 0, point = 0, power = 0;
  for (; c != -1; c = lengi_next(s)) {
    int low = tolower(c), at = used - start, is_valid = 0;
    if (used == 0 && (c == '+' || c == '-')) start = 1;
    else {
      if (at == 0) kind = low == 'i' ? 1 : low == 'n' ? 2 : 3;
      if (kind == 1) {
        if (at > 7 || low != "infinity"[at]) break;
        is_valid = at == 2 || at == 7;
      } else if (kind == 2) {
        if (at < 4 ? low != "nan("[at] : number[used - 1] == ')' || !isalnum(c) && c != '_' && c != ')') break;
        is_valid = at == 2 || c == ')';
      } else if (power) {
        if (isdigit(c)) is_valid = 1;
        else if (at != power + 1 || c != '+' && c != '-') break;
      } else if (at == 1 && low == 'x' && number[start] == '0') {
        is_hex = 1;
        digits = 0;
      } else if (is_hex ? isxdigit(c) : isdigit(c)) digits = is_valid = 1;
      else if (c == '.' && !point) {
        point = 1;
        is_valid = digits;
      } else if (digits && low == (is_hex ? 'p' : 'e')) power = at;
      else break;
    }
    lengi_collect(number, &used, c);
    if (is_valid) valid = used;
    if (--width == 0) {
      c = -1;
      break;
    }
  }
  lengi_back(s, c);
  while (used > valid) lengi_back(s, (unsigned char)number[--used]);
  number[used] = 0;
  return used;
}

static int lengi_collect_float(struct lengi_source *s, int c, int width, char *number) {
  int used = 0, first, is_hex = 0, digits = 0, point = 0, power = 0, last = 0;
  if (c == '+' || c == '-') {
    lengi_collect(number, &used, c);
    c = --width ? lengi_next(s) : -1;
  }
  first = used;
  if (c != -1 && (tolower(c) == 'n' || tolower(c) == 'i')) {
    int is_number = tolower(c) == 'n';
    if (!lengi_scan_word(s, &c, &width, number, &used, is_number ? "nan" : "inf")) {
      lengi_back(s, c);
      return 0;
    }
    if (!is_number && width && c != -1 && tolower(c) == 'i' &&
        !lengi_scan_word(s, &c, &width, number, &used, "inity")) {
      lengi_back(s, c);
      return 0;
    }
    if (width) lengi_back(s, c);
  } else {
    if (c == '0') {
      lengi_collect(number, &used, c);
      digits = 1;
      c = --width ? lengi_next(s) : -1;
      if (c != -1 && tolower(c) == 'x') {
        lengi_collect(number, &used, c);
        is_hex = 1;
        digits = 0;
        c = --width ? lengi_next(s) : -1;
      }
    }
    while (c != -1) {
      if (power ? isdigit(c) : is_hex ? isxdigit(c) : isdigit(c)) digits = 1;
      else if (power && last == power && (c == '+' || c == '-')) {}
      else if (digits && !power && tolower(c) == (is_hex ? 'p' : 'e')) power = point = c;
      else if (c == '.' && !point) point = c;
      else break;
      lengi_collect(number, &used, c);
      last = c;
      if (--width == 0) break;
      c = lengi_next(s);
    }
    if (width) lengi_back(s, c);
    if (used == first || is_hex && used == first + 2) return 0;
  }
  number[used] = 0;
  return used;
}

static int lengi_scan_float(struct lengi_source *s, int c, int width, int size, void *to) {
  char number[1002], *end;
  if (!(is_bsd ? lengi_bsd_float(s, c, width, number) : lengi_collect_float(s, c, width, number))) return 0;
  if (is_bsd && !to) return 1;
  if (size == 4) {
    float x = strtof(number, &end);
    if (end != number && to) *(float *)to = x;
  } else {
    double x = strtod(number, &end);
    if (end != number && to) *(double *)to = x;
  }
  return end != number;
}

static int lengi_scan_integer(struct lengi_source *s, int c, int width, int base, int is_signed, int size, void *to) {
  char number[1002];
  int used = 0, first, prefix = 0;
  if (c == '+' || c == '-') {
    lengi_collect(number, &used, c);
    c = --width ? lengi_next(s) : -1;
  }
  first = used;
  if (c == '0') {
    lengi_collect(number, &used, c);
    c = --width ? lengi_next(s) : -1;
    if (c != -1 && tolower(c) == 'x' && (base == 0 || base == 16)) {
      base = 16;
      prefix = c;
      c = --width ? lengi_next(s) : -1;
    } else if (c != -1 && tolower(c) == 'b' && s->has_binary && (base == 0 || base == 2)) {
      base = 2;
      c = --width ? lengi_next(s) : -1;
    } else if (base == 0) base = 8;
  }
  if (base == 0) base = 10;
  while (c != -1) {
    int digit = isdigit(c) ? c - '0' : isxdigit(c) ? tolower(c) - 'a' + 10 : 99;
    if (digit >= base) break;
    prefix = 0;
    if (used > first && number[first] == '0') used = first;
    if (used < 200) lengi_collect(number, &used, c);
    if (--width == 0) break;
    c = lengi_next(s);
  }
  if (width) lengi_back(s, c);
  if (is_bsd && prefix) lengi_back(s, prefix);
  if (used == first) {
    if (is_bsd && used) lengi_back(s, number[0]);
    return 0;
  }
  if (is_bsd && !to) return 1;
  number[used] = 0;
  long value = is_signed ? strtol(number, 0, base) : (long)strtoul(number, 0, base);
  if (to) lengi_put_integer(to, size, value);
  return 1;
}

static int lengi_scan(struct lengi_source *s, const char *format, va_list list) {
  int done = 0, c;
  for (; *format; format++) {
    if (isspace((unsigned char)*format)) {
      lengi_back(s, lengi_after_space(s));
      continue;
    }
    if (*format != '%') {
      c = lengi_next(s);
      if (c == -1) return done ? done : -1;
      if (c != (unsigned char)*format) { lengi_back(s, c); return done; }
      continue;
    }
    int is_skipped = 0, width = 0, size = 4, is_owned = 0, is_long = 0;
    format++;
    while (*format == '*' || *format == '\'') if (*format++ == '*') is_skipped = 1;
    while (isdigit((unsigned char)*format)) {
      if (width < 100000000) width = width * 10 + *format - '0';
      format++;
    }
    if (*format == '$') scanf_with_numbered_arguments();
""" & OwnText & """
    if (*format == 'h') { size = 2; if (*++format == 'h') { size = 1; format++; } }
    else if (*format == 'l') { size = 8; is_long = 1; if (*++format == 'l') format++; }
    else if (*format == 'q' || *format == 'j' || *format == 'z' || *format == 't') { size = 8; format++; }
    else if (*format == 'L') {
      size = 8;
      if (strchr("aAeEfFgG", *++format)) """ & LongDouble & """
    }
    int kind = *format;
    if (kind == 0) return done;
    if (kind == 'C' || kind == 'S') scanf_with_wide_text();
    if (kind == 'n') {
      if (!is_skipped) lengi_put_integer(__builtin_va_arg(list, void *), size, s->count);
      continue;
    }
    c = kind == '[' || kind == 'c' ? lengi_next(s) : lengi_after_space(s);
    if (kind == '%') {
      if (c == -1) return done ? done : -1;
      if (c != '%') { lengi_back(s, c); return done; }
      continue;
    }
    if (kind == 'c' || kind == 's' || kind == '[') {
      struct lengi_text text = {0};
      const char *set = 0, *set_end = 0;
      int is_other = 0;
      if (is_long) scanf_with_wide_text();
      if (kind == '[') {
        format++;
        if (*format == '^') { is_other = 1; format++; }
        set = format;
        if (*format == ']') format++;
        while (*format && *format != ']') format++;
        if (!*format) { lengi_back(s, c); return done; }
        set_end = format;
      }
      if (width == 0) width = kind == 'c' ? 1 : 2147483647;
      if (c == -1) return done ? done : -1;
      if (kind == '[' && lengi_is_in(set, set_end, c) == is_other) { lengi_back(s, c); return done; }
      if (!is_skipped && is_owned) {
        text.owner = __builtin_va_arg(list, char **);
        text.room = 100;
        text.place = *text.owner = malloc(text.room);
        if (!text.place) return done ? done : -1;
      } else if (!is_skipped) {
        text.place = __builtin_va_arg(list, char *);
        text.room = -1ul;
      }
      while (c != -1) {
        if (kind == 's' && isspace(c) || kind == '[' && lengi_is_in(set, set_end, c) == is_other) {
          lengi_back(s, c);
          break;
        }
        if (!lengi_add(&text, c)) return done ? done : -1;
        if (--width == 0) break;
        c = lengi_next(s);
      }
      if (kind != 'c' && !lengi_add(&text, 0)) return done ? done : -1;
      if (!is_skipped && is_owned && text.used < text.room) {
        char *shorter = realloc(text.place, text.used);
        if (shorter) *text.owner = shorter;
      }
      if (!is_skipped) done++;
      continue;
    }
    if (width == 0) width = 2147483647;
    if (c == -1) return done ? done : -1;
    int is_right;
    void *to = 0;
    if (!strchr("diuoxXpaAeEfFgG", kind) && !(kind == 'b' && s->has_binary)) { lengi_back(s, c); return done; }
    if (!is_skipped) to = __builtin_va_arg(list, void *);
    if (kind == 'p') size = 8;
    if (strchr("aAeEfFgG", kind)) is_right = lengi_scan_float(s, c, width, is_long || size == 8 ? 8 : 4, to);
    else if (kind == 'p' && c == '(' && !is_bsd) {
      const char *word = "nil)";
      while (*word && (c = lengi_next(s)) == *word) word++;
      is_right = !*word;
      if (!is_right) lengi_back(s, c);
      else if (to) *(void **)to = 0;
    } else {
      int base = kind == 'i' ? 0 : kind == 'o' ? 8 : kind == 'b' ? 2 : strchr("xXp", kind) ? 16 : 10;
      is_right = lengi_scan_integer(s, c, width, base, kind == 'd' || kind == 'i', size, to);
    }
    if (!is_right) return done;
    if (!is_skipped) done++;
  }
  return done;
}

int vfscanf(FILE *file, const char *format, va_list list) {
  struct lengi_source s = {0, file, 0, 0};
  return lengi_scan(&s, format, list);
}

int vscanf(const char *format, va_list list) { return vfscanf(stdin, format, list); }

static int lengi_scan_text(const char *text, const char *format, va_list list, int has_binary) {
  struct lengi_source s = {text, 0, 0, has_binary};
  strlen(text);
  return lengi_scan(&s, format, list);
}

int vsscanf(const char *text, const char *format, va_list list) { return lengi_scan_text(text, format, list, 0); }

int fscanf(FILE *file, const char *format, ...) {
  va_list list;
  __builtin_va_start(list, format);
  return vfscanf(file, format, list);
}

int scanf(const char *format, ...) {
  va_list list;
  __builtin_va_start(list, format);
  return vfscanf(stdin, format, list);
}

int sscanf(const char *text, const char *format, ...) {
  va_list list;
  __builtin_va_start(list, format);
  return lengi_scan_text(text, format, list, 0);
}

int __isoc23_vfscanf(FILE *file, const char *format, va_list list) {
  struct lengi_source s = {0, file, 0, 1};
  return lengi_scan(&s, format, list);
}

int __isoc23_vscanf(const char *format, va_list list) { return __isoc23_vfscanf(stdin, format, list); }
int __isoc23_vsscanf(const char *text, const char *format, va_list list) {
  return lengi_scan_text(text, format, list, 1);
}

int __isoc23_fscanf(FILE *file, const char *format, ...) {
  va_list list;
  __builtin_va_start(list, format);
  return __isoc23_vfscanf(file, format, list);
}

int __isoc23_scanf(const char *format, ...) {
  va_list list;
  __builtin_va_start(list, format);
  return __isoc23_vfscanf(stdin, format, list);
}

int __isoc23_sscanf(const char *text, const char *format, ...) {
  va_list list;
  __builtin_va_start(list, format);
  return lengi_scan_text(text, format, list, 1);
}

int vasprintf(char **to, const char *format, va_list list) {
  va_list again;
  __builtin_va_copy(again, list);
  int size = vsnprintf(0, 0, format, list);
  *to = 0;
  if (size < 0) return -1;
  char *text = malloc((size_t)size + 1);
  if (!text) return -1;
  vsnprintf(text, (size_t)size + 1, format, again);
  *to = text;
  return size;
}

int asprintf(char **to, const char *format, ...) {
  va_list list;
  __builtin_va_start(list, format);
  return vasprintf(to, format, list);
}

void *reallocarray(void *block, size_t count, size_t size) {
  size_t all;
  if (__builtin_mul_overflow(count, size, &all)) {
    *""" & ErrnoPlace & """() = 12;
    return 0;
  }
  return realloc(block, all);
}

int mkstemp(char *);
int unlink(const char *);
int close(int);

FILE *tmpfile(void) {
  char name[] = "/tmp/tmpfileXXXXXX";
  int file = mkstemp(name);
  if (file < 0) return 0;
  unlink(name);
  FILE *result = fdopen(file, "w+");
  if (!result) close(file);
  return result;
}

int pipe(int *);
int socketpair(int, int, int, int *);
int fcntl(int, int, ...);
int waitpid(int, int *, int);
int posix_spawn_file_actions_init(void *);
int posix_spawn_file_actions_destroy(void *);
int posix_spawn_file_actions_adddup2(void *, int, int);
int posix_spawn_file_actions_addclose(void *, int);
int posix_spawn(int *, const char *, const void *, const void *, char *const *, char *const *);

static struct { FILE *file; int process; } children[64];
static long child_guard[8] = {""" & LockSign & """};

void popen_of_more_than_64_programs(void);

FILE *popen(const char *command, const char *mode) {
  int reads = 0, writes = 0, stays_closed = 0, is_bad = 0, ends[2], process, code, i;
  long actions[16];
  char *arguments[] = {"sh", "-c", (char *)command, 0};
  FILE *file;
  int is_both = is_bsd && strchr(mode, '+');
  if (is_bsd) {
    reads = is_both || strcmp(mode, "r") == 0;
    writes = !is_both && strcmp(mode, "w") == 0;
  } else for (; *mode; mode++) {
    if (*mode == 'r') reads = 1;
    else if (*mode == 'w') writes = 1;
    else if (*mode == 'e') stays_closed = 1;
    else is_bad = 1;
  }
  if (is_bad || reads == writes) {
    *""" & ErrnoPlace & """() = 22;
    return 0;
  }
  if ((is_both ? socketpair(1, 1, 0, ends) : pipe(ends)) != 0) return 0;
  int own = ends[writes], other = ends[reads], target = reads;
  fcntl(own, 2, 1);
  posix_spawn_file_actions_init(actions);
  pthread_mutex_lock(child_guard);
  for (i = 0; i < 64; i++)
    if (children[i].file) posix_spawn_file_actions_addclose(actions, fileno(children[i].file));
  if (other != target) posix_spawn_file_actions_adddup2(actions, other, target);
  if (is_both) posix_spawn_file_actions_adddup2(actions, target, 0);
  if (other != target && !(is_both && other == 0)) posix_spawn_file_actions_addclose(actions, other);
  code = posix_spawn(&process, "/bin/sh", actions, 0, arguments, environ);
  posix_spawn_file_actions_destroy(actions);
  close(other);
  file = code == 0 ? fdopen(own, is_both ? "r+" : reads ? "r" : "w") : 0;
  if (file) {
    if (!stays_closed) fcntl(own, 2, 0);
    for (i = 0; i < 64 && children[i].file; i++) {}
    if (i == 64) popen_of_more_than_64_programs();
    children[i].file = file;
    children[i].process = process;
  } else close(own);
  pthread_mutex_unlock(child_guard);
  if (code) *""" & ErrnoPlace & """() = code;
  return file;
}

int pclose(FILE *file) {
  int process = 0, status, result, closed;
  pthread_mutex_lock(child_guard);
  for (int i = 0; i < 64 && !process; i++)
    if (file && children[i].file == file) {
      process = children[i].process;
      children[i].file = 0;
    }
  pthread_mutex_unlock(child_guard);
  if (!process && is_bsd) return -1;
  closed = fclose(file);
  if (!process) return closed;
  do result = waitpid(process, &status, 0); while (result == -1 && *""" & ErrnoPlace & """() == 4);
  return result == -1 ? -1 : status;
}

struct option { const char *name; int has_arg; int *flag; int val; };

char *optarg;
int optind = 1, opterr = 1, optopt = '?';
static char *option_rest;
static int first_other, last_other, options_begun, option_order;

const char *getprogname(void);

static const char *lengi_program(char **arguments) { return is_bsd ? getprogname() : arguments[0]; }

static void lengi_move_options(char **arguments) {
  int moved = optind - last_other;
  for (int i = 0; i < moved; i++) {
    char *option = arguments[last_other + i];
    for (int k = last_other + i; k > first_other + i; k--) arguments[k] = arguments[k - 1];
    arguments[first_other + i] = option;
  }
  first_other += moved;
  last_other = optind;
}

static int lengi_long_option(int count, char **arguments, const char *letters, const struct option *all, int *index,
                             int is_only, int is_loud, const char *prefix) {
  const struct option *found = 0, *o;
  int is_unclear = 0, at = 0;
  size_t length = strcspn(option_rest, "=");
  char *value = option_rest + length;
  const char *program = lengi_program(arguments), *name;
  for (o = all; o->name && !found; o++)
    if (strncmp(o->name, option_rest, length) == 0 && strlen(o->name) == length) { found = o; at = o - all; }
  if (!found)
    for (o = all; o->name; o++)
      if (strncmp(o->name, option_rest, length) == 0) {
        if (!found) { found = o; at = o - all; }
        else if (is_only || found->has_arg != o->has_arg || found->flag != o->flag || found->val != o->val)
          is_unclear = 1;
      }
  if (is_unclear) {
    if (is_loud) {
      fprintf(stderr, unclear_name, program, prefix, (int)(is_bsd ? length : strlen(option_rest)), option_rest);
      if (*unclear_choice)
        for (o = all; o->name; o++)
          if (strncmp(o->name, option_rest, length) == 0) fprintf(stderr, unclear_choice, prefix, o->name);
      fprintf(stderr, "\n");
    }
    option_rest = 0;
    optind++;
    optopt = 0;
    return '?';
  }
  if (!found) {
    if (is_only && arguments[optind][1] != '-' && strchr(letters, *option_rest)) return -1;
    if (is_loud) fprintf(stderr, bad_name, program, prefix, option_rest);
    option_rest = 0;
    optind++;
    optopt = 0;
    return '?';
  }
  name = is_bsd ? option_rest : found->name;
  if (!is_bsd) length = strlen(name);
  optind++;
  option_rest = 0;
  if (*value) {
    if (!found->has_arg) {
      if (is_loud) fprintf(stderr, other_argument, program, prefix, (int)length, name);
      optopt = is_bsd && found->flag ? 0 : found->val;
      return '?';
    }
    optarg = value + 1;
  } else if (found->has_arg == 1) {
    if (optind >= count) {
      if (is_loud) fprintf(stderr, no_long_argument, program, prefix, (int)length, name);
      optopt = is_bsd && found->flag ? 0 : found->val;
      return *letters == ':' ? ':' : '?';
    }
    optarg = arguments[optind++];
  }
  if (index) *index = at;
  if (found->flag) {
    *found->flag = found->val;
    return 0;
  }
  return found->val;
}

static int lengi_option(int count, char **arguments, const char *letters, const struct option *all, int *index,
                        int is_only) {
  if (count < 1) return -1;
  optarg = 0;
  if (optind == 0 || optreset || !options_begun) {
    optreset = 0;
    if (optind == 0) optind = 1;
    first_other = last_other = optind;
    option_rest = 0;
    option_order = *letters == '-' ? 1 : *letters == '+' || getenv("POSIXLY_CORRECT") ? 0 : 2;
    options_begun = 1;
  }
  if (*letters == '-' || *letters == '+') letters++;
  int is_loud = opterr && *letters != ':';
  if (!option_rest || !*option_rest) {
    if (last_other > optind) last_other = optind;
    if (first_other > optind) first_other = optind;
    if (option_order == 2) {
      if (first_other != last_other && last_other != optind) lengi_move_options(arguments);
      else if (last_other != optind) first_other = optind;
      while (optind < count && (arguments[optind][0] != '-' || !arguments[optind][1])) optind++;
      last_other = optind;
    }
    if (optind != count && strcmp(arguments[optind], "--") == 0) {
      optind++;
      if (first_other != last_other && last_other != optind) lengi_move_options(arguments);
      else if (first_other == last_other) first_other = optind;
      last_other = count;
      optind = count;
    }
    if (optind == count) {
      if (first_other != last_other) optind = first_other;
      return -1;
    }
    if (arguments[optind][0] != '-' || !arguments[optind][1]) {
      if (option_order == 0) return -1;
      optarg = arguments[optind++];
      return 1;
    }
    if (all && arguments[optind][1] == '-') {
      option_rest = arguments[optind] + 2;
      return lengi_long_option(count, arguments, letters, all, index, is_only, is_loud, "--");
    }
    option_rest = arguments[optind] + 1;
    if (all && is_only && (arguments[optind][2] || !strchr(letters, arguments[optind][1]))) {
      int result = lengi_long_option(count, arguments, letters, all, index, is_only, is_loud, "-");
      if (result != -1) return result;
    }
  }
  char c = *option_rest++;
  const char *letter = strchr(letters, c);
  if (!*option_rest) optind++;
  if (!letter || c == ':' || c == ';') {
    if (is_loud) fprintf(stderr, bad_letter, lengi_program(arguments), c);
    optopt = c;
    return '?';
  }
  int is_long = all && letter[0] == 'W' && letter[1] == ';';
  if (letter[1] == ':' && letter[2] == ':') {
    if (*option_rest) { optarg = option_rest; optind++; }
    option_rest = 0;
  } else if (letter[1] == ':' || is_long) {
    if (*option_rest) { optarg = option_rest; optind += !is_long; }
    else if (optind == count) {
      if (is_loud) fprintf(stderr, no_argument, lengi_program(arguments), c);
      optopt = c;
      c = *letters == ':' ? ':' : '?';
      option_rest = 0;
      return c;
    } else {
      optarg = arguments[optind];
      optind += !is_long;
    }
    option_rest = 0;
    if (is_long) {
      option_rest = optarg;
      optarg = 0;
      return lengi_long_option(count, arguments, letters, all, index, 0, is_loud, "-W ");
    }
  }
  return c;
}

static int lengi_bsd_getopt(int count, char **arguments, const char *letters) {
  if (optreset || !option_rest || !*option_rest) {
    char *text = optind < count ? arguments[optind] : "";
    optreset = 0;
    option_rest = 0;
    if (*text != '-' || !text[1] && !strchr(letters, '-')) return -1;
    if (text[1] == '-' && !text[2]) {
      optind++;
      return -1;
    }
    option_rest = text[1] ? text + 1 : text;
  }
  char c = *option_rest++;
  const char *letter = strchr(letters, c);
  optopt = c;
  if (c == ':' || !letter) {
    if (!*option_rest) optind++;
    if (opterr && *letters != ':') fprintf(stderr, "%s: illegal option -- %c\n", arguments[0], c);
    return '?';
  }
  optarg = 0;
  if (letter[1] != ':') {
    if (!*option_rest) optind++;
    return c;
  }
  if (*option_rest) optarg = option_rest;
  else if (letter[2] != ':') {
    optind++;
    if (optind < count) optarg = arguments[optind];
  }
  option_rest = 0;
  optind++;
  if (optarg || letter[2] == ':') return c;
  if (*letters == ':') return ':';
  if (opterr) fprintf(stderr, no_argument, arguments[0], c);
  return '?';
}

static int lengi_long(int count, char **arguments, const char *letters, const struct option *all, int *index,
                      int is_only) {
  int result = lengi_option(count, arguments, letters, all, index, is_only);
  if (is_bsd && result == -1) options_begun = 0;
  return result;
}

int getopt(int count, char *const *arguments, const char *letters) {
  if (is_bsd) return lengi_bsd_getopt(count, (char **)arguments, letters);
  return lengi_option(count, (char **)arguments, letters, 0, 0, 0);
}

int getopt_long(int count, char *const *arguments, const char *letters, const struct option *all, int *index) {
  return lengi_long(count, (char **)arguments, letters, all, index, 0);
}

int getopt_long_only(int count, char *const *arguments, const char *letters, const struct option *all, int *index) {
  return lengi_long(count, (char **)arguments, letters, all, index, 1);
}

char *strsep(char **text, const char *ends) {
  char *begin = *text, *end;
  if (!begin) return 0;
  end = begin + strcspn(begin, ends);
  *text = *end ? end + 1 : 0;
  if (*end) *end = 0;
  return begin;
}

char *strcasestr(const char *text, const char *part) {
  for (;; text++) {
    size_t i = 0;
    while (part[i] && tolower((unsigned char)text[i]) == tolower((unsigned char)part[i])) i++;
    if (!part[i]) return (char *)text;
    if (!*text) return 0;
  }
}

void *memrchr(const void *block, int c, size_t size) {
  const unsigned char *bytes = block;
  while (size--)
    if (bytes[size] == (unsigned char)c) return (void *)(bytes + size);
  return 0;
}

char *stpncpy(char *to, const char *text, size_t size) {
  size_t i = 0, end;
  for (; i < size && text[i]; i++) to[i] = text[i];
  end = i;
  for (; i < size; i++) to[i] = 0;
  return to + end;
}

int strcoll(const char *a, const char *b) { return strcmp(a, b); }

size_t strxfrm(char *to, const char *text, size_t size) {
  size_t length = strlen(text);
  if (size) memcpy(to, text, length < size ? length + 1 : size);
  return length;
}

double rint(double);
double round(double);
float rintf(float);
float roundf(float);

static long lengi_to_long(double x) {
  if (x >= -0x1p63 && x < 0x1p63) return (long)x;
  if (is_bsd && x != x) return 0;
  return is_bsd && x > 0 ? 0x7fffffffffffffff : (-0x7fffffffffffffff - 1);
}

long lround(double x) { return lengi_to_long(round(x)); }
long lrint(double x) { return lengi_to_long(rint(x)); }
long lroundf(float x) { return lengi_to_long(roundf(x)); }
long lrintf(float x) { return lengi_to_long(rintf(x)); }
long long llround(double x) { return lround(x); }
long long llrint(double x) { return lrint(x); }
long long llroundf(float x) { return lroundf(x); }
long long llrintf(float x) { return lrintf(x); }

double ldexp(double, int);
double frexp(double, int *);
double modf(double, double *);
double scalbn(double x, int power) { return ldexp(x, power); }

double scalbln(double x, long power) {
  return ldexp(x, power > 100000 ? 100000 : power < -100000 ? -100000 : (int)power);
}

float ldexpf(float x, int power) {
  int before = *""" & ErrnoPlace & """();
  float result = ldexp(x, power);
  *""" & ErrnoPlace & """() = before;
  if (!is_bsd && x != 0 && x - x == 0 && (result == 0 || result - result != 0)) *""" & ErrnoPlace & """() = 34;
  return result;
}

float scalbnf(float x, int power) { return ldexpf(x, power); }
float frexpf(float x, int *power) { return frexp(x, power); }

float modff(float x, float *whole) {
  double up, rest = modf(x, &up);
  *whole = up;
  return rest;
}

double logb(double x) {
  int power;
  if (x == 0) return -1 / (x * x);
  if (x - x != 0) return x * x;
  frexp(x, &power);
  return power - 1;
}

float logbf(float x) { return logb(x); }

int ilogb(double x) {
  int power;
  if (x == 0 || x - x != 0) {
    if (!is_bsd) *""" & ErrnoPlace & """() = 33;
    return x == 0 || x != x ? -2147483647 - 1 : 2147483647;
  }
  frexp(x, &power);
  return power - 1;
}

int ilogbf(float x) { return ilogb(x); }

double difftime(long end, long start) {
  unsigned long a = end, b = start;
  return end >= start ? (double)(a - b) : -(double)(b - a);
}

struct tm;
int snprintf(char *, size_t, const char *, ...);
struct tm *localtime(const long *);
struct tm *localtime_r(const long *, struct tm *);

static char *lengi_time_text(const int *t, char *to, int room) {
  char year[24], text[128];
  static const char days[] = "SunMonTueWedThuFriSat", months[] = "JanFebMarAprMayJunJulAugSepOctNovDec";
  if (!t && !is_bsd) {
    *""" & ErrnoPlace & """() = 22;
    return 0;
  }
  const char *day = t[6] < 0 || t[6] > 6 ? "???" : days + 3 * t[6];
  const char *month = t[4] < 0 || t[4] > 11 ? "???" : months + 3 * t[4];
  long y = 1900l + t[5];
  if (!is_bsd) snprintf(year, sizeof year, "%ld", y);
  else if (y < 0) snprintf(year, sizeof year, "-%ld%02ld", -y / 100, -y % 100);
  else snprintf(year, sizeof year, "%s%04ld", y > 9999 ? "    " : "", y);
  int length = snprintf(text, sizeof text, "%.3s %.3s%3d %.2d:%.2d:%.2d %s\n", day, month, t[3], t[2], t[1], t[0],
                        year);
  if (!is_bsd && t[5] > 2147483647 - 1900 || length >= room) {
    *""" & ErrnoPlace & """() = is_bsd ? 84 : 75;
    return 0;
  }
  return memcpy(to, text, length + 1);
}

static char time_text[114];
char *asctime_r(const struct tm *t, char *to) { return lengi_time_text((const int *)t, to, 26); }
char *asctime(const struct tm *t) { return lengi_time_text((const int *)t, time_text, sizeof time_text); }

char *ctime(const long *seconds) {
  struct tm *t = localtime(seconds);
  return t ? asctime(t) : 0;
}

char *ctime_r(const long *seconds, char *to) {
  long parts[7];
  struct tm *t = localtime_r(seconds, (struct tm *)parts);
  return t ? asctime_r(t, to) : 0;
}

""" & Categories & """
static char *lengi_no_locale(void) {
  *""" & ErrnoPlace & """() = 2;
  return 0;
}

static int lengi_is_c(const char *name) {
  return !name || !*name || strcmp(name, "C") == 0 || strcmp(name, "POSIX") == 0;
}

static char locale_names[7][8] = {"C", "C", "C", "C", "C", "C", "C"};

static char *lengi_bsd_locale(int category, const char *name) {
  static char all[56];
  char *to = all;
  int is_posix[7], is_list = name && !category && strchr(name, '/'), i;
  const char *next = is_list ? name + strspn(name, "/") : name;
  if (is_list && !*next) {
    *""" & ErrnoPlace & """() = 22;
    return 0;
  }
  for (i = 1; name && i <= last_category; i++) {
    if (category && i != category) continue;
    const char *one = next;
    if (!*name) {
      one = getenv("LC_ALL");
      if (!one || !*one) one = getenv(category_names[i]);
      if (!one || !*one) one = getenv("LANG");
      if (!one || !*one) one = "C";
    }
    size_t length = is_list ? strcspn(one, "/") : strlen(one);
    is_posix[i] = length == 5 && strncmp(one, "POSIX", 5) == 0;
    if (!is_posix[i] && (length != 1 || *one != 'C')) return lengi_no_locale();
    size_t rest = length + strspn(one + length, "/");
    if (is_list && one[rest]) next = one + rest;
  }
  for (i = 1; name && i <= last_category; i++)
    if (!category || i == category) memcpy(locale_names[i], is_posix[i] ? "POSIX" : "C", is_posix[i] ? 6 : 2);
  if (category) return locale_names[category];
  for (i = 2; i <= last_category && strcmp(locale_names[i], locale_names[1]) == 0; i++) {}
  if (i > last_category) return locale_names[1];
  for (i = 1; i <= last_category; i++) {
    size_t length = strlen(locale_names[i]);
    memcpy(to, locale_names[i], length);
    to += length;
    *to++ = i < last_category ? '/' : 0;
  }
  return all;
}

char *setlocale(int category, const char *name) {
  if (category < 0 || category > last_category) {
    *""" & ErrnoPlace & """() = 22;
    return 0;
  }
  if (is_bsd) return lengi_bsd_locale(category, name);
  if (name && !*name) {
    name = getenv("LC_ALL");
    if (!name || !*name)
      for (int i = 0; i <= 6; i++) {
        if (i == all_categories || category != all_categories && i != category) continue;
        name = getenv(category_names[i]);
        if (!name || !*name) name = getenv("LANG");
        if (!lengi_is_c(name)) return lengi_no_locale();
      }
  }
  return lengi_is_c(name) ? "C" : lengi_no_locale();
}

struct lconv {
  char *decimal_point, *others[9];
  char numbers[14];
};

struct lconv *localeconv(void) {
  static struct lconv plain = {
    ".", {"", "", "", "", "", "", "", "", ""}, {127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127}
  };
  return &plain;
}

size_t wcslen(const int *text) {
  size_t length = 0;
  while (text[length]) length++;
  return length;
}

static int lengi_wide_of(int c) {
  if (c < 128) return c;
  """ & HighByte & """
}

static int lengi_byte_of(int c) {
  if (c >= 0 && c <= """ & WideLimit & """) return c;
  *""" & ErrnoPlace & """() = """ & BadWide & """;
  return -1;
}

size_t mbrtowc(int *to, const char *text, size_t size, void *state) {
  if (!text) return 0;
  if (size == 0) return -2;
  int c = lengi_wide_of((unsigned char)*text);
  if (c == -1) return -1;
  if (to) *to = c;
  return c != 0;
}

""" & (when defined(macosx): "int ___mb_cur_max" else: "size_t __ctype_get_mb_cur_max") & """(void) { return 1; }

int mbtowc(int *to, const char *text, size_t size) {
  if (size == 0) return text ? -1 : 0;
  return mbrtowc(to, text, size, 0);
}

int mblen(const char *text, size_t size) { return mbtowc(0, text, size); }

size_t wcrtomb(char *to, int c, void *state) {
  if (!to) return 1;
  int byte = lengi_byte_of(c);
  if (byte == -1) return -1;
  *to = byte;
  return 1;
}

int wctomb(char *to, int c) { return to ? (int)wcrtomb(to, c, 0) : 0; }

size_t mbstowcs(int *to, const char *text, size_t size) {
  size_t i = 0;
  for (; !to || i < size; i++) {
    int c = lengi_wide_of((unsigned char)text[i]);
    if (c == -1) return -1;
    if (to) to[i] = c;
    if (c == 0) break;
  }
  return i;
}

size_t wcstombs(char *to, const int *text, size_t size) {
  size_t i = 0;
  for (; !to || i < size; i++) {
    int c = lengi_byte_of(text[i]);
    if (c == -1) return -1;
    if (to) to[i] = c;
    if (c == 0) break;
  }
  return i;
}

static int lengi_c_locale;

void *newlocale(int mask, const char *name, void *base) {
  if (!name) {
    *""" & ErrnoPlace & """() = 22;
    return 0;
  }
  if (!*name) name = getenv("LC_ALL");
  if (!name || !*name) name = getenv("LANG");
  if (!lengi_is_c(name)) {
    *""" & ErrnoPlace & """() = 2;
    return 0;
  }
  return &lengi_c_locale;
}

void *duplocale(void *locale) { return locale; }

void freelocale(void *locale) {}

static int lengi_wide_digit(int c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'z') return c - 'a' + 10;
  return c >= 'A' && c <= 'Z' ? c - 'A' + 10 : 36;
}

static unsigned long lengi_wide_number(const int *text, int **end, int base, int is_signed, int is_c23) {
  const int *at = text;
  unsigned long value = 0, most = -1;
  int is_negative = 0, is_large = 0;
  if (base < 0 || base == 1 || base > 36) {
    if (is_bsd && end) *end = (int *)text;
    *""" & ErrnoPlace & """() = 22;
    return 0;
  }
  while (*at == ' ' || *at >= 9 && *at <= 13) at++;
  if (*at == '-' || *at == '+') is_negative = *at++ == '-';
  if (*at == '0') {
    int next = at[1] | 32;
    int known = next == 'x' ? 16 : is_c23 && next == 'b' ? 2 : 0;
    if (known && (base == 0 || base == known) && lengi_wide_digit(at[2]) < known) {
      at += 2;
      base = known;
    }
  }
  if (base == 0) base = *at == '0' ? 8 : 10;
  if (is_signed) most = (most >> 1) + is_negative;
  const int *first = at;
  for (int digit; (digit = lengi_wide_digit(*at)) < base; at++) {
    if (value > (most - digit) / base) is_large = 1;
    else value = value * base + digit;
  }
  if (end) *end = (int *)(at == first ? text : at);
  if (is_large) {
    *""" & ErrnoPlace & """() = 34;
    return most;
  }
  return is_negative ? -value : value;
}

long strtoimax(const char *text, char **end, int base) { return strtol(text, end, base); }
unsigned long strtoumax(const char *text, char **end, int base) { return strtoul(text, end, base); }
long strtol_l(const char *text, char **end, int base, void *locale) { return strtol(text, end, base); }
long long strtoll_l(const char *text, char **end, int base, void *locale) { return strtol(text, end, base); }
unsigned long strtoul_l(const char *text, char **end, int base, void *locale) { return strtoul(text, end, base); }
unsigned long long strtoull_l(const char *text, char **end, int base, void *locale) {
  return strtoul(text, end, base);
}
long wcstol(const int *text, int **end, int base) { return lengi_wide_number(text, end, base, 1, 0); }
long long wcstoll(const int *text, int **end, int base) { return lengi_wide_number(text, end, base, 1, 0); }
long wcstoimax(const int *text, int **end, int base) { return lengi_wide_number(text, end, base, 1, 0); }
unsigned long wcstoul(const int *text, int **end, int base) { return lengi_wide_number(text, end, base, 0, 0); }
unsigned long long wcstoull(const int *text, int **end, int base) { return lengi_wide_number(text, end, base, 0, 0); }
unsigned long wcstoumax(const int *text, int **end, int base) { return lengi_wide_number(text, end, base, 0, 0); }
long wcstol_l(const int *text, int **end, int base, void *locale) {
  return wcstol(text, end, base);
}
long long wcstoll_l(const int *text, int **end, int base, void *locale) {
  return wcstoll(text, end, base);
}
unsigned long wcstoul_l(const int *text, int **end, int base, void *locale) {
  return wcstoul(text, end, base);
}
unsigned long long wcstoull_l(const int *text, int **end, int base, void *locale) {
  return wcstoull(text, end, base);
}
long __isoc23_strtoimax(const char *text, char **end, int base) { return __isoc23_strtol(text, end, base); }
unsigned long __isoc23_strtoumax(const char *text, char **end, int base) { return __isoc23_strtoul(text, end, base); }
long __isoc23_strtol_l(const char *text, char **end, int base, void *locale) {
  return __isoc23_strtol(text, end, base);
}
long long __isoc23_strtoll_l(const char *text, char **end, int base, void *locale) {
  return __isoc23_strtol(text, end, base);
}
unsigned long __isoc23_strtoul_l(const char *text, char **end, int base, void *locale) {
  return __isoc23_strtoul(text, end, base);
}
unsigned long long __isoc23_strtoull_l(const char *text, char **end, int base, void *locale) {
  return __isoc23_strtoul(text, end, base);
}
long __isoc23_wcstol(const int *text, int **end, int base) { return lengi_wide_number(text, end, base, 1, 1); }
long long __isoc23_wcstoll(const int *text, int **end, int base) { return lengi_wide_number(text, end, base, 1, 1); }
long __isoc23_wcstoimax(const int *text, int **end, int base) { return lengi_wide_number(text, end, base, 1, 1); }
unsigned long __isoc23_wcstoul(const int *text, int **end, int base) {
  return lengi_wide_number(text, end, base, 0, 1);
}
unsigned long long __isoc23_wcstoull(const int *text, int **end, int base) {
  return lengi_wide_number(text, end, base, 0, 1);
}
unsigned long __isoc23_wcstoumax(const int *text, int **end, int base) {
  return lengi_wide_number(text, end, base, 0, 1);
}
long __isoc23_wcstol_l(const int *text, int **end, int base, void *locale) {
  return __isoc23_wcstol(text, end, base);
}
long long __isoc23_wcstoll_l(const int *text, int **end, int base, void *locale) {
  return __isoc23_wcstoll(text, end, base);
}
unsigned long __isoc23_wcstoul_l(const int *text, int **end, int base, void *locale) {
  return __isoc23_wcstoul(text, end, base);
}
unsigned long long __isoc23_wcstoull_l(const int *text, int **end, int base, void *locale) {
  return __isoc23_wcstoull(text, end, base);
}
"""
