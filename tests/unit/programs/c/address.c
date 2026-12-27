// The address of a socket is a transparent union in the header of glibc. An address as text.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <stdio.h>
#include <sys/socket.h>
int main(void) {
  struct sockaddr_in in = { .sin_family = AF_INET };
  struct sockaddr any = { 0 };
  socklen_t size = sizeof(any);
  int s = socket(AF_INET, SOCK_STREAM, 0);
  printf("%d ", bind(s, (struct sockaddr *)&in, sizeof(in)));
  printf("%d ", getsockname(s, &any, &size));
  in.sin_addr.s_addr = htonl(0x7f000001);
  setvbuf(stdout, 0, _IOFBF, 4096);
  printf("%s ", inet_ntoa(in.sin_addr));
  printf("%d %u %d\n", any.sa_family == AF_INET, size, getpeername(s, &in, &size));
}
