/* Mappings and later changes of their file. With the argument b or w it uses a page behind the end. */
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/uio.h>
#include <unistd.h>

int main(int argc, char **argv) {
  char name[] = "mapping.XXXXXX", text[8] = "";
  int file = mkstemp(name);
  long page = getpagesize();
  unlink(name);
  if (argc > 1) {
    write(file, "0123456789", 10);
    char *p = mmap(0, 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE, file, 0);
    printf("%c %d\n", p[9], p[page - 1]);
    fflush(stdout);
    if (argv[1][0] == 'w') p[page + 5] = 1;
    return p[page + 5];
  }

  /* longer than the file, which grows later */
  char *all = mmap(0, 3 * page, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0);
  char *view = mmap(0, 3 * page, PROT_READ, MAP_SHARED, file, 0);
  char *own = mmap(0, 3 * page, PROT_READ, MAP_PRIVATE, file, page);
  ftruncate(file, page);
  all[1] = 'a';
  write(file, "xyz", 3);
  printf("%.3s %.3s\n", all, view);
  pwrite(file, "next", 4, page);
  close(file);
  printf("%s %s %s\n", all + page, view + page, own);
  file = -1;
  munmap(own, 3 * page);
  munmap(view, 3 * page);
  munmap(all, 3 * page);

  /* what is written to the file stays there */
  char other[] = "mapping.XXXXXX";
  file = mkstemp(other);
  unlink(other);
  ftruncate(file, 2 * page);
  all = mmap(0, 2 * page, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0);
  char *second = mmap(0, page, PROT_READ, MAP_SHARED, file, page);
  struct iovec parts[] = {{"one", 3}, {"two", 3}};
  lseek(file, page - 2, SEEK_SET);
  writev(file, parts, 2);
  all[0] = '0';
  printf("%.6s %.4s\n", all + page - 2, second);
  ftruncate(file, page + 1);
  ftruncate(file, 2 * page);
  printf("%s %s\n", all + page, second);
  munmap(all, 2 * page);
  pread(file, text, 4, page - 2);
  printf("%s ", text);
  pread(file, text, 1, 0);
  printf("%c\n", text[0]);

#ifdef __linux__
  /* there pwrite only appends to such a file */
  all = mmap(0, 3 * page, PROT_READ, MAP_SHARED, file, 0);
  fcntl(file, F_SETFL, O_APPEND);
  pwrite(file, "end", 3, 0);
  printf("%c %s\n", all[0], all + 2 * page);
#endif
  return 0;
}
