// Sockets on this computer, and errors of poll and fcntl.
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <unistd.h>

static struct sockaddr_in address;

static void *client(void *arg) {
  int fd = socket(AF_INET, SOCK_STREAM, 0), one = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
  if (connect(fd, (struct sockaddr *)&address, sizeof address) != 0) perror("connect");
  char b[16] = {0};
  send(fd, "hello", 5, 0);
  recv(fd, b, sizeof b, MSG_WAITALL);
  close(fd);
  return (void *)(long)(b[0] + b[1]);
}

int main(void) {
  int server = socket(AF_INET, SOCK_STREAM, 0), one = 1, got = 0;
  socklen_t size = sizeof got;
  printf("%d ", setsockopt(server, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one));
  printf("%d ", getsockopt(server, SOL_SOCKET, SO_REUSEADDR, &got, &size));
  printf("%d %d\n", got != 0, (int)size);
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  printf("%d ", bind(server, (struct sockaddr *)&address, sizeof address));
  size = sizeof address;
  printf("%d ", getsockname(server, (struct sockaddr *)&address, &size));
  printf("%d %d\n", listen(server, 4), address.sin_port != 0);
  pthread_t t;
  pthread_create(&t, NULL, client, NULL);
  struct sockaddr_in from;
  size = sizeof from;
  int fd = accept(server, (struct sockaddr *)&from, &size);
  printf("%d %s ", from.sin_family == AF_INET, inet_ntoa(from.sin_addr));
  char b[16] = {0};
  long n = recv(fd, b, sizeof b, 0);
  printf("%ld %s\n", n, b);
  struct iovec parts[2] = {{"A", 1}, {"B", 1}};
  printf("%zd ", writev(fd, parts, 2));
  printf("%d ", shutdown(fd, SHUT_WR));
  void *sum;
  pthread_join(t, &sum);
  printf("%ld\n", (long)sum);
  close(fd);
  close(server);

  int u = socket(AF_INET, SOCK_DGRAM, 0), v = socket(AF_INET, SOCK_DGRAM, 0);
  address.sin_port = 0;
  bind(u, (struct sockaddr *)&address, sizeof address);
  size = sizeof address;
  getsockname(u, (struct sockaddr *)&address, &size);
  printf("%zd ", sendto(v, "packet", 6, 0, (struct sockaddr *)&address, sizeof address));
  struct pollfd wait = {u, POLLIN, 0};
  printf("%d ", poll(&wait, 1, 1000));
  memset(b, 0, sizeof b);
  size = sizeof from;
  n = recvfrom(u, b, 3, 0, (struct sockaddr *)&from, &size);
  printf("%ld %s %d\n", n, b, (int)size == sizeof from);
  n = recv(u, b, 3, MSG_DONTWAIT);
  printf("%ld %d ", n, errno == EAGAIN);
  int flags = fcntl(u, F_GETFL);
  n = fcntl(u, F_SETFL, flags | O_NONBLOCK);
  printf("%ld %d ", n, (fcntl(u, F_GETFL) & O_NONBLOCK) != 0);
  wait.events = POLLIN;
  printf("%d ", poll(&wait, 1, 0));
  close(u);
  n = poll(&wait, 1, 0);
  printf("%ld %d ", n, (wait.revents & POLLNVAL) != 0);
  n = recv(u, b, 1, 0);
  printf("%ld %d\n", n, errno == EBADF);
  close(v);
}
