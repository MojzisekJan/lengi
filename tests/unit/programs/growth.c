/* Procs in C for --growth, see tgrowth.nim. */
#include <stdio.h>
#include <string.h>

static int twice(const int *a, int n) {
  int found = 0;
  for (int i = 0; i < n; i++)
    for (int j = 0; j < i; j++) found += a[i] == a[j];
  return found;
}

static int sum(const int *a, int n) {
  int result = 0;
  for (int i = 0; i < n; i++) result += a[i];
  return result;
}

/* strlen reads the whole text again for each character. */
static int count(const char *s) {
  int n = 0;
  for (size_t i = 0; i < strlen(s); i++) n += s[i] == 'a';
  return n;
}

int main(void) {
  int numbers[401];
  char text[401];
  for (int i = 0; i < 400; i++) {
    numbers[i] = i;
    text[i] = 'a';
  }
  for (int n = 10; n <= 400; n = n * 3 / 2) {
    text[n] = 0;
    printf("%d %d %d\n", twice(numbers, n), sum(numbers, n), count(text));
    text[n] = 'a';
  }
  return 0;
}
