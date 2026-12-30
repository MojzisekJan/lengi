/* Functions that only Linux has, and setpgid. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dirent.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <pthread.h>
#include <sched.h>
#include <spawn.h>
#include <stdio.h>
#include <sys/epoll.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static void files(void) {
  char name[] = "/tmp/lengi_linux_c", random[32] = {0};
  struct stat about;
  _Alignas(8) char bytes[1024];
  int file = open(name, O_CREAT | O_RDWR | O_TRUNC, 0600), sum = 0;
  unlink(name);
  printf("%d ", fallocate(file, 0, 0, 100));
  fstat(file, &about);
  printf("%d ", (int)about.st_size);
  close(file);
  printf("%d ", (int)getrandom(random, sizeof random, 0));
  for (int i = 0; i < 32; i++) sum |= random[i];
  int folder = open("/", O_RDONLY | O_DIRECTORY);
  ssize_t size = getdents64(folder, bytes, sizeof bytes);
  close(folder);
  printf("%d %d\n", sum != 0, size > 0 && ((struct dirent64 *)bytes)->d_reclen > 0);
}

static void sockets(void) {
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t size = sizeof a;
  char c = 0;
  int server = socket(AF_INET, SOCK_STREAM, 0), client = socket(AF_INET, SOCK_STREAM, 0);
  bind(server, (struct sockaddr *)&a, sizeof a);
  listen(server, 1);
  getsockname(server, (struct sockaddr *)&a, &size);
  printf("%d ", connect(client, (struct sockaddr *)&a, sizeof a));
  int other = accept4(server, 0, 0, SOCK_CLOEXEC);
  printf("%d ", fcntl(other, F_GETFD));
  if (write(client, "x", 1) == 1 && read(other, &c, 1) == 1) printf("%c ", c);
  int queue = epoll_create(1);
  printf("%d %d\n", queue > other, fcntl(queue, F_GETFD));
}

static void threads(void) {
  pthread_condattr_t c;
  pthread_mutexattr_t m;
  pthread_rwlockattr_t r;
  cpu_set_t set;
  printf("%d %d ", pthread_condattr_init(&c), pthread_condattr_destroy(&c));
  printf("%d %d ", pthread_mutexattr_init(&m), pthread_mutexattr_destroy(&m));
  pthread_rwlockattr_init(&r);
  printf("%d ", pthread_rwlockattr_setkind_np(&r, PTHREAD_RWLOCK_PREFER_WRITER_NONRECURSIVE_NP));
  sched_getaffinity(0, sizeof set, &set);
  printf("%d %d ", sched_setaffinity(0, sizeof set, &set), pthread_setaffinity_np(pthread_self(), sizeof set, &set));
  printf("%d\n", gettid() == getpid());
}

static void processes(void) {
  char *args[] = {"sh", "-c", "pwd", 0}, *none[] = {0};
  posix_spawn_file_actions_t actions;
  pid_t child;
  int status = 0, folder = open("/usr", O_RDONLY | O_DIRECTORY);
  fflush(stdout);
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_addchdir_np(&actions, "/");
  posix_spawn(&child, "/bin/sh", &actions, 0, args, none);
  waitpid(child, &status, 0);
  posix_spawn_file_actions_addfchdir_np(&actions, folder);
  posix_spawn(&child, "/bin/sh", &actions, 0, args, none);
  waitpid(child, &status, 0);
  posix_spawn_file_actions_destroy(&actions);
  child = fork();
  if (child == 0) _exit(setpgid(0, 0) == 0 && getpgid(0) == getpid() ? 4 : 5);
  waitpid(child, &status, 0);
  printf("%d\n", WEXITSTATUS(status));
}

int main(void) {
  files();
  sockets();
  threads();
  processes();
  return 0;
}
