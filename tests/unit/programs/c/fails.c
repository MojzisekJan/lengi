/* An allocation and three calls that --fail-allocs and --fail-calls let fail. One argument leads to abort, two to exit(-1). */
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>
static int get(int f, char *p) {
  int n = read(f, p, 1);
  return n;
}
int main(int argc, char **argv) {
  int f = open("/dev/zero", O_RDONLY);
  char *p = malloc(2);
  if (!p && argc == 2) abort();
  if (!p && argc == 3) exit(-1);
  if (!p) return 0;
  int first = get(f, p), second = read(f, p + 1, 1);
  free(p);
  return (first < 0) + 2 * (second < 0);
}
