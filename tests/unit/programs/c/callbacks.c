/* Functions that the C library or a signal calls, before, in and after main. The argument says which ones. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <setjmp.h>
#include <signal.h>
#include <unistd.h>
#include <pthread.h>
#include <sys/wait.h>
static jmp_buf place;
static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t c = PTHREAD_COND_INITIALIZER;
static pthread_t t;
static int ready;
static char *mode;
static int depth;
static int jumps(const void *a, const void *b) { if (*(int *)a == 3 || *(int *)b == 3) longjmp(place, 5); return *(int *)a - *(int *)b; }
static int exits(const void *a, const void *b) { (void)a; (void)b; exit(9); }
static int inner(const void *a, const void *b) { return *(int *)a - *(int *)b; }
static int nested(const void *a, const void *b) {
  int x[3] = {3, 1, 2}; qsort(x, 3, 4, inner); if (x[0] != 1) abort();
  return *(int *)a - *(int *)b; }
static int locks(const void *a, const void *b) { pthread_mutex_lock(&m); int r = *(int *)a - *(int *)b; pthread_mutex_unlock(&m); return r; }
static int naps(const void *a, const void *b) { usleep(1000); return *(int *)a - *(int *)b; }
static void *worker(void *p) { pthread_mutex_lock(&m); while (!ready) pthread_cond_wait(&c, &m); pthread_mutex_unlock(&m); puts("worker"); return p; }
static void joins(void) { pthread_mutex_lock(&m); ready = 1; pthread_cond_signal(&c); pthread_mutex_unlock(&m); pthread_join(t, 0); puts("joined"); }
static void forks(void) { int s = 0; pid_t p = fork(); if (p == 0) { write(1, "child\n", 6); _exit(4); } waitpid(p, &s, 0); printf("%d\n", WEXITSTATUS(s)); }
static void again(void) { if (depth++ < 2) atexit(again); puts("again"); }
static void leaves(void) { puts("leaves"); exit(6); }
static void after(void) { puts("after"); }
static void waits(void) { sleep(1); puts("slept"); }
static void on(int s) { puts(s == SIGUSR1 ? "signal" : "other"); }
static void onJump(int s) { longjmp(place, s); }
static void signals(void) { signal(SIGUSR1, on); raise(SIGUSR1); }
static void starts(void) { pthread_t q; ready = 1; pthread_create(&q, 0, worker, 0); pthread_join(q, 0); }
static void ends(void) { if (setjmp(place) == 0) longjmp(place, 1); puts("jumped"); }
#ifdef EARLY
__attribute__((constructor)) static void early(void) { starts(); waits(); signals(); forks(); ends(); }
#endif
int main(int argc, char **argv) {
  int a[6] = {5, 2, 4, 1, 3, 0};
  setvbuf(stdout, 0, _IONBF, 0);
  mode = argv[1];
  switch (*mode) {
  case 'a': { volatile int r = setjmp(place); if (r == 0) qsort(a, 6, 4, jumps); printf("%d\n", r); return 0; }
  case 'b': qsort(a, 6, 4, exits); break;
  case 'c': qsort(a, 6, 4, nested); break;
  case 'd': qsort(a, 6, 4, locks); break;
  case 'e': pthread_create(&t, 0, worker, 0); qsort(a, 6, 4, naps); joins(); break;
  case 'f': pthread_create(&t, 0, worker, 0); atexit(joins); break;
  case 'g': atexit(forks); break;
  case 'h': atexit(again); break;
  case 'i': atexit(after); atexit(leaves); break;
  case 'j': atexit(waits); atexit(signals); atexit(ends); break;
  case 'l': atexit(starts); break;
  case 'm': signal(SIGUSR1, onJump); { volatile int r = setjmp(place); if (r == 0) raise(SIGUSR1); printf("%d\n", r == SIGUSR1); break; }
  }
  printf("%d%d%d%d%d%d\n", a[0], a[1], a[2], a[3], a[4], a[5]);
  return 0;
}
