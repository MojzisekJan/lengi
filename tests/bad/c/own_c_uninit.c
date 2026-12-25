static int pick(int x) {
  int result;
  if (x > 3) result = 1;
  return result + 1;
}
int run(void) { return pick(2); }
