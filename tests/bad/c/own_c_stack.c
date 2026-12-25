static int *address(void) {
  int x = 5;
  int *p = &x;
  return p;
}
int run(void) { return *address(); }
