// Constants with the suffixes and characters of GCC, and an enum with a number above 2^63.
#include <stdio.h>
#include <wchar.h>
#define P(x) printf("%s %ld\n", #x, (long)(x))

enum Huge { Top = 0xffffffffffffffffUL, One = 1 };

void c_gcc_numbers(void) {
  P(sizeof(1.5f32));
  P(sizeof(1.5F64));
  P(1.1f32 == 1.1f);
  P(sizeof(1.5q));
  P((double)1.5q == 1.5);
  P(sizeof(enum Huge));
  P(Top > 0);
  const wchar_t *joined = "\u00e9" L"x";     // a wide part makes all of them wide
  P(joined[0]);
  P(joined[1]);
  P(sizeof("\u00e9" L"x"));
  P(u'\U0001F600');
  P(L'ab');
  // the value of a narrow bit field is an int here too, Clang keeps the type of the field
  struct { unsigned b : 3; } s = { 1 };
  P(s.b++ - 5 < 0);
  P(({ s.b; }) - 7 < 0);
}
