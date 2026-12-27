/* The result of a function in another file, used at once. */
#include <stdio.h>
typedef struct Text Text;
typedef struct { long len, cap; } Head;
struct Text { Head head; };
Text shared = {{4, 8}};
Text *make(int n);
int main(void) {
  printf("%ld %ld %ld\n", make(1)->head.len, (*make(1)).head.cap, make(1) ? make(2)->head.len : 0);
  return 0;
}
