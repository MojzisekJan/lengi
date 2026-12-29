/* What happens at the end of a program, and output without a buffer. The argument says which part. */
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static void after(void) { puts("after"); }
static void one(void) { puts("one"); exit(6); }
static void two(void) { puts("two"); exit(7); }
static void now(void) { puts("now"); fflush(stdout); _exit(8); }
static void deep(int n) { volatile int a[20]; a[n % 20] = n; if (n == 0) exit(3); deep(n - 1); }
__attribute__((destructor)) static void over(void) { puts("over"); }
int main(int argc, char **argv) {
  atexit(after);
  switch (argv[1][0]) {
  case 'a': atexit(one); atexit(two); break;
  case 'b': atexit(one); atexit(two); exit(1);
  case 'c': atexit(now); break;
  case 'd': atexit(abort); break;
  case 'e': deep(20000);
  case 'f': setvbuf(stdout, NULL, _IONBF, 0); printf("x"); write(1, "y", 1); putchar('z'); write(1, "\n", 1); break;
  case 'g': printf("%d", setvbuf(stdout, NULL, _IOLBF, 0)); puts("x"); write(1, "y\n", 2); break;
  case 'h': printf("%d %d\n", setvbuf(stdin, NULL, _IONBF, 0), setvbuf(stdout, NULL, 7, 0) != 0); break;
  case 'i': { FILE *f = fopen("nimcache/buffer.txt", "w"); setvbuf(f, NULL, _IONBF, 0); fputs("text", f);
              char s[5] = ""; FILE *g = fopen("nimcache/buffer.txt", "r"); fread(s, 1, 4, g); puts(s); fclose(f); fclose(g); break; }
  }
  return 5;
}
