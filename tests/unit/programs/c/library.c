/* Functions of the C library that few programs need. */
#define _GNU_SOURCE
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static void zones(void) {
  const char *names[] = {"Europe/Stockholm", "UTC", "EST5EDT,M3.2.0,M11.1.0"};
  time_t when[] = {500000000, 1508547600};
  for (int z = 0; z < 3; z++) {
    setenv("TZ", names[z], 1);
    for (int i = 0; i < 2; i++) {
      struct tm *x = localtime(&when[i]);
      printf("%d:%02d dst %d %s\n", x->tm_hour, x->tm_min, x->tm_isdst, x->tm_zone);
    }
  }
}

static void files(void) {
  char name[] = "/tmp/lengi-library-XXXXXX";
  int fd = mkstemp(name);
  if (write(fd, "one two\n", 8) != 8) return;
  char *all = mmap(0, 8, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  all[0] = 'O';
  printf("msync %d\n", msync(all, 8, MS_SYNC));
  FILE *f = fopen(name, "r");
  char line[32];
  printf("%s", fgets(line, sizeof line, f));
  int last = fgetc(f), end = feof(f) != 0;
  clearerr(f);
  printf("%d %d %d\n", last, end, feof(f) != 0);
  f = freopen(name, "a+", f);
  fputs("three\n", f);
  rewind(f);
  while (fgets(line, sizeof line, f)) printf("%s", line);
  fclose(f);
  munmap(all, 8);
  close(fd);
  unlink(name);
}

int main(void) {
  printf("%d %d %d %d\n", ffs(0), ffs(-2147483647 - 1), __builtin_ffsll(1LL << 40), __builtin_ffs(12));
  printf("%d %d\n", __builtin_parity(7), __builtin_parityll(3ULL << 40));
  zones();
  files();
  pthread_attr_t a;
  size_t guard, size;
  int state;
  pthread_attr_init(&a);
  pthread_attr_setguardsize(&a, 8192);
  pthread_attr_getguardsize(&a, &guard);
  pthread_attr_setstacksize(&a, 1 << 20);
  pthread_attr_getstacksize(&a, &size);
  pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
  pthread_attr_getdetachstate(&a, &state);
  printf("%zu %zu %d\n", guard, size, state == PTHREAD_CREATE_DETACHED);
  pthread_attr_destroy(&a);
  pthread_rwlockattr_t r;
  pthread_rwlock_t lock;
  pthread_rwlockattr_init(&r);
  printf("%d", pthread_rwlock_init(&lock, &r));
  printf("%d", pthread_rwlock_rdlock(&lock));
  printf("%d\n", pthread_rwlock_unlock(&lock));
  pthread_rwlock_destroy(&lock);
  pthread_rwlockattr_destroy(&r);
  return 0;
}
