// Calls of the system whose rare results are easy to get wrong. The argument chooses the case.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <linux/futex.h>
#include <sys/epoll.h>
#include <sys/syscall.h>
#include <sys/timerfd.h>
#endif

static void nothing(int sig) {}

enum { Large = 300000 };
static char sent[Large], got[Large];
static void *reader(void *p) {
  long n = 0, k;
  while ((k = read(*(int *)p, got + n, Large - n)) > 0) n += k;
  return (void *)n;
}

static void *twice(void *p) {
  int fd = *(int *)p;
  send(fd, "ab", 2, 0);
  usleep(1000);
  send(fd, "cd", 2, 0);
  close(fd);
  return NULL;
}

#ifdef __linux__
static int word;
static long futex(int op, long value, unsigned bits) { return syscall(SYS_futex, &word, op, value, NULL, NULL, bits); }
static void *waiter(void *bits) {
  futex(FUTEX_WAIT_BITSET, 0, (unsigned)(long)bits);
  return NULL;
}
#endif

int main(int count, char **args) {
  if (count < 2) return 1;
  switch (args[1][0]) {
  case 'p': {
    FILE *f = fopen("/dev/null", "w");
    int a = fputc('a', f), b = putc(200, f), c = fputc('!', stderr);
    printf("%d %d %d\n", a, b, c);
    fclose(f);
    break;
  }
  case 'i': {
    printf("%d\n", fclose(stdin));
    if (count > 2) fgetc(stdin);
    break;
  }
  case 's': {
    struct timespec t = {0, 1000}, left = {5, 6};
    int r = nanosleep(&t, &left);
    printf("%d %ld %ld\n", r, (long)left.tv_sec, left.tv_nsec);
    for (int i = 0; i < 3; i++) nanosleep(&t, &t);
    printf("%ld\n", t.tv_nsec);
    break;
  }
  case 'a': {
    struct sigaction a = {0}, old = {0};
    a.sa_handler = nothing;
    a.sa_flags = SA_RESTART | SA_NODEFER;
    sigaddset(&a.sa_mask, SIGUSR2);
    int r = sigaction(SIGUSR1, &a, NULL), s = sigaction(SIGUSR1, NULL, &old);
    printf("%d %d %d ", r, s, old.sa_handler == nothing);
    printf("%d %d ", (old.sa_flags & SA_RESTART) != 0, (old.sa_flags & SA_NODEFER) != 0);
    printf("%d %d %d\n", (old.sa_flags & SA_RESETHAND) != 0, sigismember(&old.sa_mask, SIGUSR2), sigismember(&old.sa_mask, SIGUSR1));
    signal(SIGUSR2, nothing);
    r = sigaction(SIGUSR2, NULL, &old);
    printf("%d %d\n", r, (old.sa_flags & SA_RESTART) != 0);
    r = sigaction(100, NULL, &old);
    printf("%d %d\n", r, errno == EINVAL);
    break;
  }
  case 'w': {
    int fd[2];
    void *all;
    pthread_t t;
    for (int i = 0; i < Large; i++) sent[i] = i * 7;
    for (int way = 0; way < 4; way++) {
      long n = 0;
      struct iovec parts[2] = {{sent, 1000}, {sent + 1000, Large - 1000}};
      if (way < 2 ? pipe(fd) : socketpair(AF_UNIX, SOCK_STREAM, 0, fd)) return 2;
      memset(got, 0, Large);
      pthread_create(&t, NULL, reader, &fd[0]);
      if (way == 0) n = write(fd[1], sent, Large);
      if (way == 1) n = writev(fd[1], parts, 2);
      if (way == 2) n = write(fd[1], sent, Large);
      if (way == 3) n = send(fd[1], sent, Large, 0);
      close(fd[1]);
      pthread_join(t, &all);
      close(fd[0]);
      printf("%d %d %d  ", n == Large, (long)all == Large, memcmp(sent, got, Large));
    }
    printf("\n");
    break;
  }
  case 'r': {
    int fd[2];
    char b[8] = {0};
    pthread_t t;
    socketpair(AF_UNIX, SOCK_STREAM, 0, fd);
    pthread_create(&t, NULL, twice, &fd[1]);
    long n = recv(fd[0], b, 4, MSG_WAITALL);
    pthread_join(t, NULL);
    printf("%ld %s ", n, b);
    n = recv(fd[0], b, 8, MSG_WAITALL);
    printf("%ld\n", n);
    break;
  }
  case 'c': {
    int fd[2];
    struct sigaction a = {0};
    struct itimerval soon = {{0, 0}, {0, 50000}};
    a.sa_handler = nothing;
    a.sa_flags = SA_RESTART;
    sigaction(SIGALRM, &a, NULL);
    pipe(fd);
    setitimer(ITIMER_REAL, &soon, NULL);
    long n = write(fd[1], sent, Large);
    printf("%d\n", n > 0 && n < Large);
    break;
  }
  case 'l': {
    int fd[2];
    pipe(fd);
    write(fd[1], sent, Large);
    break;
  }
  case 'u': {
    struct sockaddr_un *u = malloc(sizeof *u);
    struct sockaddr_in *i = malloc(sizeof *i);
    int s = socket(AF_UNIX, SOCK_STREAM, 0), d = socket(AF_INET, SOCK_DGRAM, 0);
    u->sun_family = AF_UNIX;
    strcpy(u->sun_path, "system.c.socket");
    printf("%d ", bind(s, (struct sockaddr *)u, sizeof *u));
    unlink(u->sun_path);
    i->sin_family = AF_INET;
    i->sin_port = 0;
    i->sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    printf("%d\n", bind(d, (struct sockaddr *)i, sizeof *i));
    if (count > 2) bind(d, (struct sockaddr *)malloc(sizeof *i), sizeof *i);
    break;
  }
  case 'n': {
    int fd[2];
    socketpair(AF_UNIX, SOCK_STREAM, 0, fd);
    fcntl(fd[1], F_SETFL, fcntl(fd[1], F_GETFL) | O_NONBLOCK);
    long first = send(fd[1], sent, Large, 0), second = send(fd[1], sent, Large, 0);
    int full = errno == EAGAIN;
    printf("%ld %ld %d\n", first, second, full);
    break;
  }
  case 'm': {
    int fd[2];
    void *all;
    pthread_t t;
    socketpair(AF_UNIX, SOCK_STREAM, 0, fd);
    pthread_create(&t, NULL, reader, &fd[0]);
    long n = send(fd[1], sent, Large, MSG_DONTWAIT);
    close(fd[1]);
    pthread_join(t, &all);
    printf("%d %d\n", n == Large, n == (long)all);
    break;
  }
  case 'k': {
    int fd[2];
    socketpair(AF_UNIX, SOCK_STREAM, 0, fd);
    long n = send(fd[1], sent, Large, MSG_DONTWAIT);
    printf("%d\n", n > 0 && n < Large);
    break;
  }
#ifdef __linux__
  case 't': {
    usleep(1000);
    int t = timerfd_create(CLOCK_MONOTONIC, 0);
    struct itimerspec far = {{0, 0}, {9000000000, 0}}, often = {{9000000000, 0}, {0, 1}}, left;
    struct pollfd p = {t, POLLIN, 0};
    int a = timerfd_settime(t, 0, &far, NULL), b = poll(&p, 1, 1);
    timerfd_gettime(t, &left);
    printf("%d %d %d ", a, b, left.it_value.tv_sec > 8000000000);
    far.it_value.tv_sec = 1L << 60;
    a = timerfd_settime(t, 0, &far, NULL), b = poll(&p, 1, 1);
    printf("%d %d  ", a, b);
    long count = 0;
    timerfd_settime(t, 0, &often, NULL);
    a = poll(&p, 1, 10);
    b = read(t, &count, 8);
    printf("%d %d %ld ", a, b, count);
    printf("%d\n", poll(&p, 1, 1));
    break;
  }
  case 'f': {
    pthread_t a, b;
    pthread_create(&a, NULL, waiter, (void *)1);
    pthread_create(&b, NULL, waiter, (void *)6);
    usleep(10000);
    printf("%ld ", futex(FUTEX_WAKE_BITSET, 9, 8));
    printf("%ld ", futex(FUTEX_WAKE_BITSET, 9, 4));
    printf("%ld ", futex(FUTEX_WAKE_BITSET, 9, 2));
    printf("%ld ", futex(FUTEX_WAKE, 9, 0));
    pthread_join(a, NULL);
    pthread_join(b, NULL);
    printf("%ld ", futex(FUTEX_WAKE_BITSET, 9, 0));
    printf("%d\n", errno == EINVAL);
    break;
  }
  case 'e': {
    int p = epoll_create1(0), t = timerfd_create(CLOCK_MONOTONIC, 0);
    int r = epoll_ctl(p, EPOLL_CTL_ADD, t, NULL), missing = errno == EFAULT;
    struct epoll_event event = {EPOLLIN, {0}};
    printf("%d %d %d ", r, missing, epoll_ctl(p, EPOLL_CTL_ADD, t, &event));
    printf("%d\n", epoll_ctl(p, EPOLL_CTL_DEL, t, NULL));
    break;
  }
#endif
  case 'd': {
    struct tm *t = malloc(sizeof *t);
    char *b = malloc(20);
    t->tm_year = 126;
    size_t n = strftime(b, 20, "%Y %-y%%", t);
    printf("%zu %s ", n, b);
    b = malloc(20);
    n = strftime(b, 20, "", t);
    printf("%zu [%s] ", n, b);
    n = strftime(b, 3, "%Y", t);
    printf("%zu\n", n);
    struct tm late = {0};
    late.tm_year = late.tm_mon = 2147483647;
    late.tm_wday = -1;
    long r = mktime(&late);
    printf("%ld %d %d\n", r, late.tm_wday, late.tm_mon == 2147483647);
    if (count > 2) strftime(b, 20, args[2], t);
    break;
  }
  }
  return 0;
}
