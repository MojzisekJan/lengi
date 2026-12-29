// Jumps into blocks and past declarations, and switches inside of switches.
#include <stdio.h>

static int inner(int a, int b) {
  switch (a) {
    case 1:
      switch (b) { case 1: return 11; case 2 ... 4: return 12; default: return 10; }
    case 2: {
      int kept = b;
      switch (b) { default: kept = 9; case 1: kept++; }
      return kept + 20;
    }
    default: b = -b;
    case 3: return b;
  }
}

static int jumps(int n) {
  int sum = 0;
  if (n > 5) goto deep;
  {
    int a = 1;
    {
      int b;
    deep:
      b = n;
      a = b + 1;
      for (int i = 0; i < 2; i++) { int c = i + b; sum += c; }
      sum += a;
    }
  }
  { int d = 100; sum += d; }
  if (n-- == 7) goto deep;
  return sum;
}

int main(void) {
  for (int a = 0; a < 4; a++)
    for (int b = 0; b < 6; b++) printf("%d ", inner(a, b));
  printf("\n%d %d\n", jumps(2), jumps(7));
}
