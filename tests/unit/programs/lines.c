#include <stdio.h>
static int twice(int x) {
  return 2 * x;
}
int never(int x) {
  if (x) x++;
  return x;
}
int main(int argc, char **argv) {
  switch (argc) {
  case 1: puts("one"); break;
  case 2:
    puts("two");
    break;
  default: return 3;
  }
  for (int i = 0; i < 3; i++)
    if (i == 5)
      puts("five");
  printf("%d\n", twice(2));
  return 0;
}
