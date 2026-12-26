#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static int run(char *command, posix_spawn_file_actions_t *actions, posix_spawnattr_t *attr, char **env) {
  char *args[] = {"sh", "-c", command, NULL};
  pid_t pid = 0;
  int status = 0, problem = posix_spawnp(&pid, "sh", actions, attr, args, env);
  if (problem != 0) return -problem;
  if (waitpid(pid, &status, 0) != pid) return -1000;
  return WIFEXITED(status) ? WEXITSTATUS(status) : 1000 + WTERMSIG(status);
}

int run_spawns(void) {
  char text[64];
  char *env[] = {"WORD=value", NULL};
  char *args[] = {"none", NULL};
  int ends[2];
  posix_spawn_file_actions_t actions;
  posix_spawnattr_t attr;
  sigset_t set, other;
  short flags = 0;
  pid_t pid = -5;

  printf("%d\n", run("exit 3", NULL, NULL, environ));

  if (pipe(ends) != 0) return 1;
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_addclose(&actions, ends[0]);
  posix_spawn_file_actions_adddup2(&actions, ends[1], 1);
  posix_spawn_file_actions_addopen(&actions, 5, "/dev/null", O_RDONLY, 0);
  printf("%d\n", posix_spawn_file_actions_addclose(&actions, -1) == EBADF);
  posix_spawn_file_actions_t copy = actions;
  printf("%d\n", run("echo $WORD; read x <&5 || exit 4", &copy, NULL, env));
  posix_spawn_file_actions_destroy(&actions);
  close(ends[1]);
  ssize_t n = read(ends[0], text, sizeof text);
  close(ends[0]);
  printf("%.*s", (int)n, text);

  sigemptyset(&set);
  sigaddset(&set, SIGTERM);
  sigaddset(&set, SIGHUP);
  sigdelset(&set, SIGHUP);
  printf("%d %d\n", sigismember(&set, SIGTERM), sigismember(&set, SIGHUP));
  posix_spawnattr_init(&attr);
  posix_spawnattr_setsigmask(&attr, &set);
  posix_spawnattr_setpgroup(&attr, 0);
  posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETPGROUP);
  posix_spawnattr_getflags(&attr, &flags);
  posix_spawnattr_getsigmask(&attr, &other);
  printf("%d %d\n", flags == (POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETPGROUP), sigismember(&other, SIGTERM));
  printf("%d\n", run("kill -TERM $$; exit 6", NULL, &attr, environ));      /* the signal is blocked */
  posix_spawnattr_setflags(&attr, 0);
  printf("%d\n", run("kill -TERM $$; exit 6", NULL, &attr, environ) == 1000 + SIGTERM);
  posix_spawnattr_destroy(&attr);

  printf("%d\n", posix_spawn(&pid, "/no/such/program", NULL, NULL, args, environ) == ENOENT);
  fflush(stdout);
  return 0;
}
