/* iconv, and functions of the C library found by name. With an argument it converts with a closed converter. */
#include <dlfcn.h>
#include <errno.h>
#include <iconv.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
  char in[] = "a\xc3\xa9\xe2\x82\xac!";
  char out[16];
  char *from = in, *to = out;
  size_t left = strlen(in), room = 4;
  iconv_t c = iconv_open("UTF-16LE", "UTF-8");
  size_t r = iconv(c, &from, &left, &to, &room);
  printf("%d %d %zu %zu %d\n", r == (size_t)-1, errno == E2BIG, left, room, (int)(from - in));
  room = 12;
  r = iconv(c, &from, &left, &to, &room);
  printf("%zu %zu %zu:", r, left, room);
  for (char *p = out; p < to; p++) printf(" %02x", *p & 255);
  iconv(c, 0, 0, 0, 0);
  printf("\n%d", iconv_close(c));
  printf(" %d\n", iconv_open("no such", "UTF-8") == (iconv_t)-1);
  void *lib = dlopen("libc.so.6", RTLD_NOW);
  size_t (*length)(const char *) = (size_t (*)(const char *))dlsym(lib, "strlen");
  printf("%zu %d %d\n", length("seven c"), dlsym(lib, "no_such_function") == 0, dlclose(lib));
  if (argc > 1) iconv(c, &from, &left, &to, &room);
  return 0;
}
