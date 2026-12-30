/* Calls that read memory without a value, or that get a wrong pointer. The argument says which one. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <glob.h>
#include <iconv.h>
#include <linux/futex.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
static void *nothing(void *p) { return p; }

int main(int argc, char **argv) {
  int word = 0;
  char *list[2], text[8] = "a b";
  switch (argv[1][0]) {
  case 'a': { unsigned x; __atomic_fetch_add(&word, x, __ATOMIC_RELAXED); break; }
  case 'b': { char *rest; strtok_r(0, " ", &rest); break; }
  case 'c': environ = list; system("true"); break;
  case 'd': { glob_t found; globfree(&found); break; }
  case 'e': { struct addrinfo *entry = malloc(sizeof *entry); freeaddrinfo(entry); break; }
  case 'f': dlclose(text); break;
  case 'g': {
    iconv_t c = iconv_open("UTF-8", "UTF-16LE"); char *from; size_t left = 2;
    iconv(c, &from, &left, 0, 0);
    break;
  }
  case 'h': list[0] = "true"; execv("/bin/true", list); break;
  case 'i': { struct sigaction action; action.sa_handler = SIG_DFL; sigaction(SIGUSR1, &action, 0); break; }
  case 'j': { struct epoll_event e; e.data.fd = 0; epoll_ctl(epoll_create1(0), EPOLL_CTL_ADD, 0, &e); break; }
  case 'k': { struct pollfd p; p.events = POLLIN; poll(&p, 1, 0); break; }
  case 'l': { struct pollfd p; p.fd = 0; poll(&p, 1, 0); break; }
  case 'm': {
    struct msghdr m; m.msg_name = 0; m.msg_namelen = m.msg_controllen = 0; m.msg_iovlen = 1;
    sendmsg(1, &m, 0);
    break;
  }
  case 'n': {
    struct msghdr m; m.msg_namelen = m.msg_controllen = m.msg_iovlen = 0; m.msg_iov = 0;
    sendmsg(1, &m, 0);
    break;
  }
  case 'o': { struct iovec part; part.iov_base = text; writev(1, &part, 1); break; }
  case 'p': { posix_spawnattr_t a; posix_spawnattr_destroy(&a); break; }
  case 'q': {
    posix_spawnattr_t a; sigset_t s; posix_spawnattr_init(&a); posix_spawnattr_setsigmask(&a, &s);
    break;
  }
  case 'r': syscall(SYS_futex, &word, FUTEX_WAKE_BITSET, 1); break;
  case 's': { struct timespec *limit; syscall(SYS_futex, &word, FUTEX_WAIT, 0, limit); break; }
  case 't': {
    pthread_t t; pthread_create(&t, 0, nothing, 0); if (fork() == 0) pthread_join(t, 0);
    pthread_join(t, 0); wait(0);
    break;
  }
  }
  return 0;
}
