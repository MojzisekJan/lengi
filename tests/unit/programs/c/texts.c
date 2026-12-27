// Characters and texts: escapes, UTF-8, wide texts and digraphs.
#include <stdio.h>
#include <string.h>
#include <wchar.h>

static void bytes(const void *p, size_t n) {
  for (size_t i = 0; i < n; i++) printf("%02x", ((const unsigned char *)p)[i]);
  putchar(' ');
}
[[maybe_unused]] static int unused;
[[noreturn, gnu::cold]] static void never(void) { for (;;) { } }

int main(void) <%
  bytes("\a\b\t\n\v\f\r\e\\\"\'\?\0", 13);
  bytes("\x41\101\1012\xff", 5);
  bytes("\u017e\u20ac\U0001f600", 10);
  puts("");
  bytes("žluť €😀", sizeof "žluť €😀");
  bytes(u8"ž", sizeof u8"ž");
  bytes(L"ž😀", sizeof L"ž😀");
  bytes(u"ž😀", sizeof u"ž😀");
  bytes(U"\u017e😀", sizeof U"\u017e😀");
  puts("");
  printf("%d %d %d %d %d\n", '\xff', '\377' == -1, L'ž', u'€', (int)U'😀');
  printf("%zu %zu %zu\n", sizeof "a" "\0b" "c", sizeof(L"abc" L"def") / sizeof(wchar_t), strlen("a" "b"));
  int a<:2:> = <%1, 2%>;
  char exact[3] = "abc", more[6] = "ab", list[] = {"xyz"};
  wchar_t w[] = L"wide", three[3] = L"abc";
  unsigned short s[4] = u"ab";
  printf("%d %.3s %d%d %zu %zu %d %d %d\n", a[1], exact, more[2], more[5], sizeof list, sizeof w / sizeof *w, w[4], three[2] == 'c', s[3]);
  printf("%d %d %d %lu %g %g\n", 0b101, 0x1F, 017, 10UL, 0x1.8p1, .5e+1);
  printf("%c%c%c %d\n", "abc"[1], 1["xyz"], *"q", "same" != 0);
  if (unused) never();
%>
