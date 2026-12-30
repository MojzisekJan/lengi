/* Calls that lengi does not support. The argument says which one. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <glob.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/timerfd.h>
#include <sys/wait.h>
#include <unistd.h>
#include <wchar.h>

static void share(void) { mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0); }
static void timer(void) { timerfd_create(CLOCK_MONOTONIC, 0); }
static void onSignal(int sig, siginfo_t *info, void *p) {}
static int onError(const char *path, int error) { return 0; }

int main(int argc, char **argv) {
  char *args[] = {"true", 0};
  pid_t child;
  glob_t found = {0};
  struct sigaction action = {0};
  struct flock lock = {0};
  switch (argv[1][0]) {
  case 'a': share(); fork(); break;
  case 'b': timer(); fork(); break;
  case 'c': share(); return system("true");
  case 'd': timer(); return system("true");
  case 'e': share(); execv("/bin/true", args); break;
  case 'f': share(); posix_spawn(&child, "/bin/true", 0, 0, args, args + 1); break;
  case 'g': timer(); posix_spawn(&child, "/bin/true", 0, 0, args, args + 1); break;
  case 'h': action.sa_sigaction = onSignal; action.sa_flags = SA_SIGINFO; sigaction(SIGUSR1, &action, 0); break;
  case 'i': action.sa_handler = SIG_DFL; action.sa_flags = SA_NOCLDWAIT; sigaction(SIGUSR1, &action, 0); break;
  case 'j': { int on = 1; ioctl(0, FIONBIO, &on); break; }
  case 'k': glob("*", GLOB_DOOFFS, 0, &found); break;
  case 'l': glob("*", 0, onError, &found); break;
  case 'm': freopen(0, "r", stdin); break;
  case 'n': pthread_exit(0); break;
  case 'o': { struct rusage used; wait4(-1, 0, 0, &used); break; }
  case 'p': { struct timeval now; struct timezone zone; gettimeofday(&now, &zone); break; }
  case 'q': {
    char extra[32] = {0}; struct msghdr m = {.msg_control = extra, .msg_controllen = 32};
    sendmsg(1, &m, 0);
    break;
  }
  case 'r': printf("%2000000d", 1); break;
  case 's': printf("%ls", L"\u00e9"); break;
  case 't': dlopen(0, RTLD_NOW); break;
  case 'u': { struct rlimit most; getrlimit(RLIMIT_STACK, &most); setrlimit(RLIMIT_STACK, &most); break; }
  case 'v': fcntl(1, F_SETLK, &lock); break;
  case 'w': {
    posix_spawnattr_t a; posix_spawnattr_init(&a);
    posix_spawnattr_setflags(&a, POSIX_SPAWN_SETSCHEDPARAM);
    break;
  }
  case 'x': { int n; printf("%n", &n); break; }
  case 'y': dlsym(dlopen("libc.so.6", RTLD_NOW), "a64l"); break;
  case 'z': dlopen("libresolv.so.2", RTLD_NOW); break;
  }
  return 0;
}
