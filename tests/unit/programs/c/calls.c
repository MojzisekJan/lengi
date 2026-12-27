// Calls of the C library that a program rarely makes. The argument chooses a wrong one.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

int main(int argc, char **argv) {
  switch (argc > 1 ? argv[1][0] : ' ') {
  case 'f': free((void *)4096); break;
  case 'm': memset(argv, 0, 1); break;
  case 'a': abort();
  default: break;
  }
  char name[] = "nimcache/callsXXXXXX";
  int fd = mkstemp(name);
  struct stat st;
  printf("%d %d", fchmod(fd, 0640), flock(fd, LOCK_EX | LOCK_NB));
  fstat(fd, &st);
  printf(" %o\n", st.st_mode & 0777);
  dprintf(fd, "%s %d\n", "text", 5);
  lseek(fd, 0, SEEK_SET);
  char b[20] = {0};
  printf("%zd %s", read(fd, b, 19), b);
  close(fd);
  unlink(name);
  printf("%d %d %d\n", __builtin_parity(7), __builtin_parityll(3), getppid() > 0 && getpid() > 0 && getgid() == getegid());
  int r = msync((void *)(1 << 20), 1 << 16, MS_SYNC);
  printf("%d %d\n", r, errno == ENOMEM);
  fputc('e', stderr);
  fputs("rr\n", stderr);
  fprintf(stderr, "%d %d %d\n", fileno(stderr), ferror(stderr), feof(stderr));
  printf("%d %d\n", fileno(stdout), ferror(stdout));
}
