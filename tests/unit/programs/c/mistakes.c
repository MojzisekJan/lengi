/* One mistake for each letter. */
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static pthread_mutex_t locks[3] = {PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER};
static pthread_cond_t cond = PTHREAD_COND_INITIALIZER;
struct flags { unsigned a : 3, b : 5; int rest; };
static struct flags shared;
static void *waits(void *p) { pthread_mutex_lock(p); pthread_cond_wait(&cond, p); return p; }
static void *setBits(void *p) { ((struct flags *)p)->b = 9; return p; }
static void *sleeps(void *p) { sleep(5); return p; }
static void *ends(void *p) { raise(SIGTERM); return p; }
static void late(void) { int *p = malloc(4); free(p); printf("%d\n", *p); }
static void other(int a, int b) { (void)a; (void)b; }
static int noValue(int x) { if (x > 100) return 1; }

int main(int argc, char **argv) {
  int x, *p; double d; void (*f)(void); size_t n;
  char *s;
  pthread_t t[3];
  jmp_buf place;
  struct flags *h = malloc(sizeof *h);
  switch (argv[1][0]) {
  case 'a': switch (x) { case 1: return 1; case 2: return 2; case 3: return 5; case 4: return 9; } break;
  case 'b': f(); break;
  case 'c': free(p); break;
  case 'd': memset(h, 0, n); break;
  case 'e': d = d * 2; break;
  case 'f': longjmp(place, 1);
  case 'g': { int a[argc - 3]; a[0] = 1; return a[0]; }
  case 'h': printf("%d\n", h->a); break;
  case 'i': for (int i = 0; i < 3; i++) pthread_create(&t[i], 0, waits, &locks[i]);
            for (int i = 0; i < 3; i++) pthread_join(t[i], 0); break;
  case 'j': pthread_create(t, 0, setBits, &shared); shared.a = 1; pthread_join(t[0], 0); break;
  case 'k': pthread_create(t, 0, setBits, &shared); x = shared.a; pthread_join(t[0], 0); return x;
  case 'l': pthread_create(t, 0, sleeps, 0); break;
  case 'm': pthread_create(t, 0, sleeps, 0); pthread_create(t + 1, 0, sleeps, 0); sleep(1); break;
  case 'n': atexit(late); break;
  case 'o': atexit((void (*)(void))other); break;
  case 'p': atexit((void (*)(void))(void *)h); break;
  case 'q': signal(SIGUSR1, (void (*)(int))(void *)h); raise(SIGUSR1); break;
  case 'r': signal(SIGUSR1, (void (*)(int))other); raise(SIGUSR1); break;
  case 's': return noValue(argc);
#ifdef __linux__
  case 't': syscall(318, h, 100, 0); break;
  case 'u': syscall(x, h); break;
#endif
  case 'v': pthread_create(t, 0, 0, 0); break;
  case 'w': x = (int)1e30; break;
  case 'x': d = (double)(h->rest); break;
  case 'y': if (d < 1) return 1; break;
  case 'z': s = malloc(4); memcpy(s, "word", 4); return strlen(s);
  case 'A': raise(SIGTERM); break;
  case 'B': pthread_create(t, 0, ends, 0); sleep(1); break;
  }
  return 0;
}
