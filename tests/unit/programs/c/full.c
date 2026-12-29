// Functions of the C library that allocate when the heap is full. It allocates until malloc gives nil: only for lengi with
// --max-heap, not for the compiled program.
#include <dirent.h>
#include <errno.h>
#include <glob.h>
#include <netdb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void show(const char *name, int isNil) {
  printf("%s %d %d\n", name, isNil, errno == ENOMEM);
  errno = 0;
}

int main(void) {
  char room[4096];
  glob_t found;
  struct addrinfo *list;
  for (int size = 1 << 20; size > 0; size /= 2)
    while (malloc(size)) ;
  errno = 0;
  show("getcwd", !getcwd(0, 0));
  show("own", !getcwd(room, sizeof room));
  show("realpath", !realpath("/", 0));
  show("strdup", !strdup("text"));
  show("fopen", !fopen("/dev/null", "r"));
  show("opendir", !opendir("/"));
  int result = glob("/", 0, 0, &found);
  show("glob", result == GLOB_NOSPACE);
  globfree(&found);
  result = getaddrinfo("127.0.0.1", "80", 0, &list);
  show("getaddrinfo", result == EAI_MEMORY);
}
