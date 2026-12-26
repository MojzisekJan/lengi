#include <spawn.h>

int spawn_twice(void) {
  posix_spawn_file_actions_t actions;
  char *args[] = {"true", 0};
  pid_t pid;
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_addclose(&actions, 7);
  posix_spawn_file_actions_destroy(&actions);
  return posix_spawn(&pid, "/bin/true", &actions, 0, args, 0);
}
