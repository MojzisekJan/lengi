## Functions of the C library that are easier to write in C than to call: they get a function of the program, or they need
## no host. A program with C files has this file too. It does not go through the preprocessor, so it has no comments.
## `qsort` is stable, like the one of glibc. `flockfile` has one lock for all files.
## `pthread_barrier_wait` counts the threads that came and the groups that are complete, 202 is the futex call.

const
  FileLockSign = when defined(macosx): "850045863" else: "0"    ## `PTHREAD_MUTEX_INITIALIZER` begins with it

const LibraryText* = """
typedef unsigned long size_t;
void *malloc(size_t);
void free(void *);
void abort(void);
void *memcpy(void *, const void *, size_t);
extern struct _IO_FILE *stderr;
int fprintf(struct _IO_FILE *, const char *, ...);
unsigned long pthread_self(void);
int pthread_mutex_lock(void *);
int pthread_mutex_unlock(void *);

void qsort(void *base, size_t count, size_t size, int (*compare)(const void *, const void *)) {
  char *from = base, *to, *room;
  if (count < 2 || size == 0) return;
  room = to = malloc(count * size);
  if (!room) abort();
  for (size_t width = 1; width < count; width *= 2) {
    for (size_t start = 0; start < count; start += 2 * width) {
      size_t mid = start + width < count ? start + width : count;
      size_t end = mid + width < count ? mid + width : count;
      size_t a = start, b = mid;
      for (size_t i = start; i < end; i++) {
        size_t next = a < mid && (b >= end || compare(from + a * size, from + b * size) <= 0) ? a++ : b++;
        memcpy(to + i * size, from + next * size, size);
      }
    }
    char *old = from;
    from = to;
    to = old;
  }
  if (from != base) memcpy(base, from, count * size);
  free(room);
}

void *bsearch(const void *key, const void *base, size_t count, size_t size,
              int (*compare)(const void *, const void *)) {
  size_t low = 0, high = count;
  while (low < high) {
    size_t mid = (low + high) / 2;
    const char *p = (const char *)base + mid * size;
    int order = compare(key, p);
    if (order == 0) return (void *)p;
    if (order < 0) high = mid;
    else low = mid + 1;
  }
  return 0;
}

void *mempcpy(void *dest, const void *source, size_t size) {
  return (char *)memcpy(dest, source, size) + size;
}

char *stpcpy(char *dest, const char *source) {
  while ((*dest = *source++)) dest++;
  return dest;
}

int memcmp(const void *, const void *, size_t);

void *memmem(const void *text, size_t size, const void *part, size_t length) {
  const char *from = text;
  for (size_t i = 0; length <= size && i <= size - length; i++)
    if (memcmp(from + i, part, length) == 0) return (void *)(from + i);
  return 0;
}

unsigned long multiply_and_fold(unsigned long a, unsigned long b) {
  unsigned long a1 = a >> 32, a0 = a & 0xFFFFFFFF, b1 = b >> 32, b0 = b & 0xFFFFFFFF;
  unsigned long middle = a1 * b0 + (a0 * b0 >> 32);
  unsigned long other = a0 * b1 + (middle & 0xFFFFFFFF);
  return a1 * b1 + (middle >> 32) + (other >> 32) ^ a * b;
}

int lengi_overflow(int op, unsigned long a, int a_below, unsigned long b, int b_below, int bits, int is_signed,
                   unsigned long *low) {
  unsigned long size, limit = 1ul << (bits - 1);
  int below = a_below, more = 0;
  if (a_below) a = -a;
  if (b_below) b = -b;
  if (op == 1) b_below = !b_below;
  if (op == 2) {
    more = __builtin_mul_overflow(a, b, &size);
    below = a_below != b_below;
  } else if (a_below == b_below) {
    size = a + b;
    more = size < a;
  } else if (a >= b) size = a - b;
  else {
    size = b - a;
    below = b_below;
  }
  *low = below ? -size : size;
  if (more) return 1;
  if (is_signed) return below ? size > limit : size >= limit;
  return below ? size != 0 : bits < 64 && size >> bits != 0;
}

int lengi_wide(int op, unsigned long a, unsigned long a1, unsigned long b, unsigned long b1, int is_signed,
               unsigned long *low, unsigned long *high) {
  unsigned long l = 0, h = 0, sign = 1ul << 63;
  switch (op) {
  case 0: l = a + b; h = a1 + b1 + (l < a); break;
  case 1: l = a - b; h = a1 - b1 - (a < b); break;
  case 2: {
    unsigned long x = a >> 32, y = a & 0xFFFFFFFF, v = b >> 32, w = b & 0xFFFFFFFF;
    unsigned long middle = x * w + (y * w >> 32), other = y * v + (middle & 0xFFFFFFFF);
    l = a * b;
    h = x * v + (middle >> 32) + (other >> 32) + a1 * b + a * b1;
    break;
  }
  case 3:
  case 4: {
    int below = is_signed && (a1 & sign), b_below = is_signed && (b1 & sign), quotient = op == 3;
    if (below) { a1 = ~a1 + (a == 0); a = -a; }
    if (b_below) { b1 = ~b1 + (b == 0); b = -b; }
    if ((b | b1) == 0 || (a1 | b1) == 0) {
      l = quotient ? a / b : a % b;
    } else {
      unsigned long q = 0, q1 = 0, r = 0, r1 = 0;
      for (int i = 127; i >= 0; i--) {
        unsigned long top = r1 >> 63;
        r1 = r1 << 1 | r >> 63;
        r = r << 1 | ((i > 63 ? a1 >> (i - 64) : a >> i) & 1);
        if (top || r1 > b1 || (r1 == b1 && r >= b)) {
          r1 = r1 - b1 - (r < b);
          r -= b;
          if (i > 63) q1 |= 1ul << (i - 64);
          else q |= 1ul << i;
        }
      }
      l = quotient ? q : r;
      h = quotient ? q1 : r1;
    }
    if (quotient ? below != b_below : below) { h = ~h + (l == 0); l = -l; }
    break;
  }
  case 5:
    if (b1 || b > 127) l = a << 64;
    else if (b > 63) h = a << (b - 64);
    else if (b == 0) { l = a; h = a1; }
    else { l = a << b; h = a1 << b | a >> (64 - b); }
    break;
  case 6: {
    unsigned long fill = is_signed && (a1 & sign) ? ~0ul : 0;
    if (b1 || b > 127) l = a >> 64;
    else if (b == 0) { l = a; h = a1; }
    else if (b == 64) { l = a1; h = fill; }
    else if (b > 64) { l = a1 >> (b - 64) | fill << (128 - b); h = fill; }
    else { l = a >> b | a1 << (64 - b); h = a1 >> b | fill << (64 - b); }
    break;
  }
  case 7: l = a & b; h = a1 & b1; break;
  case 8: l = a | b; h = a1 | b1; break;
  case 9: l = a ^ b; h = a1 ^ b1; break;
  case 10: return a == b && a1 == b1;
  case 11:
    if (is_signed) { a1 ^= sign; b1 ^= sign; }
    return a1 < b1 || (a1 == b1 && a < b);
  }
  *low = l;
  *high = h;
  return 0;
}

static unsigned long lengi_wide_top(unsigned long *a, unsigned long *a1, int is_signed, int *below) {
  unsigned long top = *a1, rest = *a, size = 0;
  *below = is_signed && top >> 63;
  if (*below) { top = ~top + (rest == 0); rest = -rest; }
  while (top) {
    rest = rest >> 1 | (rest & 1) | top << 63;
    top >>= 1;
    size++;
  }
  *a = rest;
  return size;
}

double lengi_wide_to_double(unsigned long a, unsigned long a1, int is_signed) {
  int below;
  unsigned long size = lengi_wide_top(&a, &a1, is_signed, &below);
  double x = a;
  while (size--) x *= 2;
  return below ? -x : x;
}

float lengi_wide_to_float(unsigned long a, unsigned long a1, int is_signed) {
  int below;
  unsigned long size = lengi_wide_top(&a, &a1, is_signed, &below);
  float x = a;
  while (size--) x *= 2;
  return below ? -x : x;
}

void lengi_wide_from(double x, void *to) {
  unsigned long *half = to;
  int below = x < 0;
  if (below) x = -x;
  half[1] = (unsigned long)(x * 0x1p-64);
  half[0] = (unsigned long)(x - (double)half[1] * 0x1p64);
  if (below) { half[1] = ~half[1] + (half[0] == 0); half[0] = -half[0]; }
}

char *strcpy(char *, const char *);

char *ctermid(char *name) {
  static char terminal[] = "/dev/tty";
  return name ? strcpy(name, terminal) : terminal;
}

void *memset(void *, int, size_t);
void explicit_bzero(void *to, size_t size) { memset(to, 0, size); }

const char *inet_ntop(int, const void *, char *, unsigned);
struct lengi_address { unsigned number; };
char *inet_ntoa(struct lengi_address a) {
  static char text[16];
  return (char *)inet_ntop(2, &a, text, 16);
}

int setvbuf(void *f, char *buffer, int mode, unsigned long size) { return 0; }

int fallocate(int, int, long, long);
int *__errno_location(void);
int posix_fallocate(int file, long from, long size) { return fallocate(file, 0, from, size) ? *__errno_location() : 0; }

long syscall(long, ...);

int pthread_barrier_init(int *b, const void *attributes, unsigned count) {
  if (count == 0) return 22;
  b[0] = count;
  b[1] = b[2] = 0;
  return 0;
}

int pthread_barrier_destroy(int *b) { return 0; }

int pthread_barrier_wait(int *b) {
  unsigned number = __atomic_fetch_add(b + 1, 1, 5), group = number / b[0], done;
  if ((number + 1) % b[0] == 0) {
    __atomic_fetch_add(b + 2, 1, 5);
    syscall(202, b + 2, 129, 2147483647, 0, 0, 0);
    return -1;
  }
  while ((done = __atomic_load_n(b + 2, 5)) <= group) syscall(202, b + 2, 128, done, 0, 0, 0);
  return 0;
}

static long file_lock[8] = {""" & FileLockSign & """};
static unsigned long file_owner;
static int file_depth;

void flockfile(struct _IO_FILE *file) {
  if (__atomic_load_n(&file_owner, 5) != pthread_self()) {
    pthread_mutex_lock(file_lock);
    __atomic_store_n(&file_owner, pthread_self(), 5);
  }
  file_depth++;
}

void funlockfile(struct _IO_FILE *file) {
  if (--file_depth == 0) {
    __atomic_store_n(&file_owner, 0, 5);
    pthread_mutex_unlock(file_lock);
  }
}

double fmax(double a, double b) { return a != a || a < b ? b : a; }
double fmin(double a, double b) { return a != a || a > b ? b : a; }
float fmaxf(float a, float b) { return a != a || a < b ? b : a; }
float fminf(float a, float b) { return a != a || a > b ? b : a; }

double ldexp(double x, int power) {
  union { unsigned long bits; double real; } scale;
  while (power > 1000) { x *= 0x1p1000; power -= 1000; if (x == 0 || x - x != 0) return x; }
  if (power < -1000) {
    int scaled;
    double frexp(double, int *);
    x = frexp(x, &scaled);
    if (x == 0 || x - x != 0) return x;
    power += scaled;
    if (power < -1080) return x * 0x1p-1000 * 0x1p-1000;
    if (power < -1020) { scale.bits = (unsigned long)(power + 1000 + 1023) << 52; return x * scale.real * 0x1p-1000; }
  }
  scale.bits = (unsigned long)(power + 1023) << 52;
  return x * scale.real;
}

double frexp(double x, int *power) {
  union { double real; unsigned long bits; } v = { x };
  *power = 0;
  if (x == 0 || x - x != 0) return x;
  if ((v.bits >> 52 & 2047) == 0) { v.real *= 0x1p64; *power = -64; }
  *power += (int)(v.bits >> 52 & 2047) - 1022;
  v.bits = (v.bits & ~(2047ul << 52)) | 1022ul << 52;
  return v.real;
}

double trunc(double);
double copysign(double, double);
float copysignf(float a, float b) { return copysign(a, b); }
double modf(double x, double *whole) {
  *whole = trunc(x);
  return x - x != 0 && x == x ? copysign(0, x) : copysign(x - *whole, x);
}

void __assert_fail(const char *text, const char *file, unsigned line, const char *function) {
  fprintf(stderr, "%s:%u: %s: Assertion `%s' failed.\n", file, line, function, text);
  abort();
}

void *lengi_alloca(void **list, size_t size) {
  void **p = malloc(size + 16);
  if (!p) abort();
  *p = *list;
  *list = p;
  return p + 2;
}

void lengi_release(void *list) {
  while (list) {
    void *next = *(void **)list;
    free(list);
    list = next;
  }
}
"""
