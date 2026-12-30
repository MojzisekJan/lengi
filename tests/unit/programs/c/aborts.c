/* Calls of abort while a handler of SIGABRT runs. The argument says how. */
#define _GNU_SOURCE
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>

void abort(void);

static int depth;
static sigjmp_buf outside, inside;

static void say(const char *s) { if (write(1, s, strlen(s)) < 0) _exit(1); }

static void nested(int sig) {
  say("in\n");
  if (++depth < 3) abort();
  say("out\n");
}

static void once(int sig) { say("once\n"); abort(); }

/* The second call jumps back into the handler of the first one. */
static void jumps(int sig) {
  if (++depth == 2) siglongjmp(inside, 1);
  if (sigsetjmp(inside, 1) == 0) abort();
  say("inside\n");
}

static void leaves(int sig) { say("leave\n"); siglongjmp(outside, 1); }

static void *second(void *p) {
  if (sigsetjmp(outside, 1) == 0) abort();
  say("second\n");
  return p;
}

static void starts(int sig) {
  pthread_t t;
  say("first\n");
  signal(SIGABRT, leaves);
  pthread_create(&t, NULL, second, NULL);
  pthread_join(t, NULL);
}

static void endless(int sig) { abort(); }

static void other(int sig) { say("other\n"); abort(); }

int main(int argc, char **argv) {
  struct sigaction act;
  memset(&act, 0, sizeof act);
  sigemptyset(&act.sa_mask);
  switch (argv[1][0]) {
  case 'n': signal(SIGABRT, nested); break;
  case 'o': act.sa_handler = once; act.sa_flags = SA_RESETHAND; sigaction(SIGABRT, &act, NULL); break;
  case 'j': signal(SIGABRT, jumps); break;
  case 't': signal(SIGABRT, starts); break;
  case 'e': signal(SIGABRT, endless); break;
  case 'r':
    signal(SIGABRT, leaves);
    for (int i = 0; i < 3; i++) if (sigsetjmp(outside, 1) == 0) abort();
    return 0;
  case 'b':
    depth = 2;
    signal(SIGABRT, nested);
    act.sa_handler = other;
    sigaddset(&act.sa_mask, SIGABRT);
    sigaction(SIGUSR1, &act, NULL);
    raise(SIGUSR1);
  }
  abort();
}
