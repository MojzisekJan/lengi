// A variable for which the host has no memory.
#include <stdio.h>

#ifdef LOCAL
int main(void) {
  char all[2000000000];
  all[1] = 1;
  printf("%d\n", all[1]);
}
#else
static char all[] = {[2000000000] = 1};
int main(void) { printf("%d\n", all[7]); }
#endif
