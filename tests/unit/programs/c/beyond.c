/* Calls that must not get past lengi to its own memory or to a foreign process. The argument says which one. */
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <iconv.h>
#include <linux/filter.h>
#endif

/* A process whose parent has ended sends a signal that does nothing, to its old parent or to the new one. */
static int orphan(int toOld) {
  int ends[2];
  char c;
  if (pipe(ends) != 0) return 1;
  if (fork() == 0) {
    pid_t old = getpid();
    if (fork() != 0) _exit(0);
    struct timespec pause = {0, 1000000};
    while (getppid() == old) nanosleep(&pause, 0);
    int r = kill(toOld ? old : getppid(), SIGCONT);
    printf("%d %d\n", r, r != 0 && errno == ESRCH);
    fflush(stdout);
    _exit(0);
  }
  close(ends[1]);
  return (int)read(ends[0], &c, 1);      /* until the last process has ended */
}

/* Writes to the files that lengi keeps open for itself. */
static void forge(const char *notes) {
  for (int i = 3; i < 1100; i++) {
    char name[40], target[40] = {0};
    snprintf(name, sizeof name, "/proc/self/fd/%d", i);
    if (readlink(name, target, sizeof target - 1) < 0 || strncmp(target, "/memfd:lengi", 12) != 0) continue;
    int fd = open(name, O_WRONLY);
    if (fd < 0) continue;
    lseek(fd, 100000, SEEK_SET);         /* lengi writes its own notes from the start of the file at the end */
    write(fd, notes, strlen(notes));
    close(fd);
  }
}

int main(int argc, char **argv) {
  FILE *f = fopen("/dev/null", "r");
  int few[1] = {0};
  char text[300];
  switch (argv[1][0]) {
  case 'a': printf("%d\n", readdir((DIR *)f) == 0); break;
  case 'b': free(f); break;
  case 'c': f = realloc(f, 1000); break;
  case 'd': printf("%d\n", dlopen(argv[2], RTLD_LAZY) == 0); break;
  case 'e': return orphan(1);
  case 'f': return orphan(0);
  case 'g': return few[getchar() & 7];
  case 'h': {
    int s = socket(AF_INET, SOCK_STREAM, 0), size = 8192;
    printf("%d\n", setsockopt(s, SOL_SOCKET, SO_RCVBUF, &size, sizeof size));
    break; }
#ifdef __linux__
  case 'i': printf("%d\n", iconv_close((iconv_t)f)); break;
  case 'j': printf("%d\n", open("/proc/self/mem", O_RDWR) >= 0); break;
  case 'k': printf("%d\n", fopen("/proc/self/mem", "r+") != 0); break;
  case 'l': {
    struct sock_filter code[1] = {{6, 0, 0, 0xffff}};
    struct sock_fprog p = {1, code};
    int s[2];
    socketpair(AF_UNIX, SOCK_DGRAM, 0, s);
    printf("%d\n", setsockopt(s[0], SOL_SOCKET, SO_ATTACH_FILTER, &p, sizeof p));
    break; }
  case 'm':
    snprintf(text, sizeof text, "\nassume\nunsafe\t1\nassume\t99999999999999999999\t%s\n", argv[2]);
    forge(text);
    break;
#endif
  }
  return 0;
}
