struct grid { int cells[4]; int after; };
int run(void) {
  struct grid g = { { 1, 2, 3, 4 }, 5 };
  int sum = 0;
  for (int i = 0; i <= 4; i++)
    sum += g.cells[i];
  return sum;
}
