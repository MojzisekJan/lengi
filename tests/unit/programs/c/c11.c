// The atomic functions of Clang, which its stdatomic.h uses. GCC does not have them.
#include <stdio.h>

int main(void) {
  _Atomic int a;
  _Atomic(unsigned long) b;
  int old = 1;
  __c11_atomic_init(&a, 3);
  __c11_atomic_store(&b, 40ul, 5);
  printf("%d %lu ", __c11_atomic_load(&a, 2), __c11_atomic_load(&b, 5));
  printf("%d ", __c11_atomic_exchange(&a, 4, 5));
  printf("%d ", __c11_atomic_compare_exchange_strong(&a, &old, 9, 5, 5));
  printf("%d ", old);
  while (!__c11_atomic_compare_exchange_weak(&a, &old, 9, 5, 0));
  printf("%d %d ", __c11_atomic_load(&a, 5), old);
  printf("%d ", __c11_atomic_fetch_add(&a, 5, 5));
  printf("%d ", __c11_atomic_fetch_sub(&a, 2, 5));
  printf("%d ", __c11_atomic_fetch_or(&a, 3, 5));
  printf("%d ", __c11_atomic_fetch_and(&a, 6, 5));
  printf("%d ", __c11_atomic_fetch_xor(&a, 1, 5));
  __c11_atomic_thread_fence(5);
  __c11_atomic_signal_fence(5);
  printf("%d %d\n", a, __c11_atomic_is_lock_free(4) != 0);
}
