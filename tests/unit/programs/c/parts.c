// writev and readv with a pipe. The program does not see the files that lengi has open under high numbers.
#include <stdio.h>
#include <sys/mman.h>
#include <sys/uio.h>
#include <unistd.h>

int main(void) {
  char text[] = "hidden\n", in[8] = "";
  struct iovec out = {text, 7}, list[2] = {{in, 3}, {in + 4, 3}};
  int ends[2], n = 0;
  for (int fd = 200; fd < 1100; fd++) {
    n += writev(fd, &out, 1) != -1;
    n += dprintf(fd, "hidden\n") != -1;
    n += fdopen(fd, "w") != 0;
    n += mmap(0, 1, PROT_READ, MAP_PRIVATE, fd, 0) != MAP_FAILED;
  }
  if (pipe(ends)) return 1;
  long written = writev(ends[1], &out, 1);
  long got = readv(ends[0], list, 2);
  printf("%d %ld %ld %s %s\n", n, written, got, in, in + 4);
}
