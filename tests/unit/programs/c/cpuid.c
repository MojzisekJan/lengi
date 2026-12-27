// A program that asks the processor for vector instructions is told that there are none.
#include <cpuid.h>
#include <stdio.h>
int main(void) {
  unsigned a = 1, b = 1, c = 1, d = 1;
  printf("%d ", __get_cpuid(1, &a, &b, &c, &d));
  __asm__ volatile("cpuid" : [first] "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(7), "c"(0));
  printf("%u %u %u %u\n", a, b, c, d);
}
