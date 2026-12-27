/* Functions that run before and after main. */
#include <stdio.h>
#include <stdlib.h>
#include <sys/random.h>

static int count = 10;
static int *kept;

static void second(void) __attribute__((constructor));
__attribute__((constructor(200))) static void first(int argc, char **argv) {
  kept = malloc(sizeof *kept);
  *kept = 5;
  printf("first %d %d\n", count++, argc > 0 && argv[0] != NULL);
}
static void second(void) { printf("second %d %d\n", count++, *kept); }
__attribute__((constructor(101), destructor(101))) void both(void) { printf("both %d\n", count++); }
__attribute__((destructor)) static void early(void) { printf("early %d\n", count++); }
__attribute__((destructor(300))) static void late(void) {
  printf("late %d\n", count++);
  free(kept);
}
static void registered(void) { printf("registered %d\n", count++); }

int main(void) {
  unsigned char bytes[300];
  atexit(registered);
  int small = getentropy(bytes, 16);
  printf("main %d %d\n", count++, small);
  int sum = 0;
  for (int i = 0; i < 16; i++) sum += bytes[i];
  printf("%d %d\n", sum > 0, getentropy(bytes, 300));
  exit(3);
}
