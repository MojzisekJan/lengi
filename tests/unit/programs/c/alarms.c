/* A signal comes while a thread sleeps. */
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile sig_atomic_t came;

/* The handler sleeps too, the call that it interrupts still knows how long it wanted to sleep. */
static void handler(int sig) { usleep(1000); came++; }
static void soon(void) { struct itimerval t = {{0, 0}, {0, 20000}}; setitimer(ITIMER_REAL, &t, NULL); }

/* In the child only this thread is left, so the signal is for it. */
static void *forks(void *p) {
  int status = 0;
  pid_t child = fork();
  if (child == 0) { soon(); int left = sleep(100); _exit(came == 3 && left > 50 ? 7 : 8); }
  waitpid(child, &status, 0);
  *(int *)p = WEXITSTATUS(status);
  return p;
}

int main(void) {
  signal(SIGALRM, handler);
  soon();
  int left = sleep(100);
  printf("sleep %d %d\n", left > 50 && left <= 100, came);
  soon();
  int code = usleep(900000);
  printf("usleep %d %d %d\n", code, errno == EINTR, came);
  printf("whole %d %u\n", usleep(10), sleep(1));
  fflush(stdout);
  pthread_t t;
  int status = 0;
  pthread_create(&t, NULL, forks, &status);
  pthread_join(t, NULL);
  printf("child %d\n", status);
  return 0;
}
