## Functions of the C library that are easier to write in C than to call: they get a function of the program, or they need
## no host. A program with C files has this file too. It does not go through the preprocessor, so it has no comments.
## `qsort` is stable, like the one of glibc, and sorts in place if there is no memory. `flockfile` has a lock for each of
## 64 files at a time, `users` counts who has it or waits for it.
## `pthread_barrier_wait` counts the threads that came and the groups that are complete, 202 is the futex call.

const
  FileLockSign = when defined(macosx): "850045863" else: "0"    ## `PTHREAD_MUTEX_INITIALIZER` begins with it
  RangeErrors = when defined(macosx): "0" else: "1"     ## whether `ldexp` sets `errno`
  ErrnoPlace = when defined(macosx): "__error" else: "__errno_location"

const LibraryFunctions* = ["qsort", "bsearch", "mempcpy", "stpcpy", "memmem", "ctermid", "explicit_bzero", "inet_ntoa",
  "posix_fallocate", "pthread_barrier_init", "pthread_barrier_destroy", "pthread_barrier_wait", "flockfile",
  "funlockfile", "fmax", "fmin", "fmaxf", "fminf", "ldexp", "frexp", "copysignf", "modf"]
  ## What a program without C files can call as well.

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

static void lengi_sort_in_place(char *base, size_t count, size_t size, int (*compare)(const void *, const void *)) {
  for (size_t i = 1; i < count; i++)
    for (char *p = base + i * size; p > base && compare(p - size, p) > 0; p -= size) {
      char *q = p - size;
      for (size_t k = 0; k < size; k++) { char c = p[k]; p[k] = q[k]; q[k] = c; }
    }
}

void qsort(void *base, size_t count, size_t size, int (*compare)(const void *, const void *)) {
  char *from = base, *to, *room;
  if (count < 2 || size == 0) return;
  room = to = malloc(count * size);
  if (!room) { lengi_sort_in_place(base, count, size, compare); return; }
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

int fallocate(int, int, long, long);
int *""" & ErrnoPlace & """(void);
int posix_fallocate(int file, long from, long size) {
  int before = *""" & ErrnoPlace & """(), code = fallocate(file, 0, from, size) ? *""" & ErrnoPlace & """() : 0;
  *""" & ErrnoPlace & """() = before;
  return code;
}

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

struct lengi_file_lock {
  void *file;
  long lock[8];
  unsigned long owner;
  int depth, users;
};
static struct lengi_file_lock file_locks[64];
static long file_guard[8] = {""" & FileLockSign & """};

static struct lengi_file_lock *lengi_lock_of(void *file, int change) {
  struct lengi_file_lock *found = 0;
  pthread_mutex_lock(file_guard);
  for (int i = 0; i < 64 && !found; i++)
    if (file_locks[i].file == file && (file_locks[i].users || change > 0)) found = file_locks + i;
  for (int i = 0; i < 64 && !found && change > 0; i++)
    if (!file_locks[i].file) {
      found = file_locks + i;
      found->lock[0] = """ & FileLockSign & """;
    }
  for (int i = 0; i < 64 && !found && change > 0; i++)
    if (!file_locks[i].users) found = file_locks + i;
  if (found) {
    found->file = file;
    found->users += change;
  }
  pthread_mutex_unlock(file_guard);
  return found;
}

void flockfile_of_more_than_64_files(void);

void flockfile(struct _IO_FILE *file) {
  struct lengi_file_lock *l = lengi_lock_of(file, 1);
  if (!l) flockfile_of_more_than_64_files();
  if (__atomic_load_n(&l->owner, 5) != pthread_self()) {
    pthread_mutex_lock(l->lock);
    __atomic_store_n(&l->owner, pthread_self(), 5);
  }
  l->depth++;
}

void funlockfile(struct _IO_FILE *file) {
  struct lengi_file_lock *l = lengi_lock_of(file, 0);
  if (!l) { pthread_mutex_unlock(file_guard); return; }
  if (__atomic_load_n(&l->owner, 5) != pthread_self()) { pthread_mutex_unlock(l->lock); return; }
  if (--l->depth == 0) {
    __atomic_store_n(&l->owner, 0, 5);
    pthread_mutex_unlock(l->lock);
  }
  lengi_lock_of(file, -1);
}

double fmax(double a, double b) { return a != a || a < b ? b : a; }
double fmin(double a, double b) { return a != a || a > b ? b : a; }
float fmaxf(float a, float b) { return a != a || a < b ? b : a; }
float fminf(float a, float b) { return a != a || a > b ? b : a; }

static double lengi_scaled(double x, int power) {
  union { unsigned long bits; double real; } scale;
  while (power > 1000) { x *= 0x1p1000; power -= 1000; if (x == 0 || x - x != 0) return x; }
  if (power < -1000) {
    int scaled;
    double frexp(double, int *);
    x = frexp(x, &scaled);
    if (x == 0 || x - x != 0) return x;
    if (power < -5000) power = -5000;
    power += scaled;
    if (power < -1080) return x * 0x1p-1000 * 0x1p-1000;
    if (power < -1020) { scale.bits = (unsigned long)(power + 1000 + 1023) << 52; return x * scale.real * 0x1p-1000; }
  }
  scale.bits = (unsigned long)(power + 1023) << 52;
  return x * scale.real;
}

double ldexp(double x, int power) {
  double result = lengi_scaled(x, power);
  int is_lost = x != 0 && x - x == 0 && (result == 0 || result - result != 0);
  if (is_lost && """ & RangeErrors & """) *""" & ErrnoPlace & """() = 34;
  return result;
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
