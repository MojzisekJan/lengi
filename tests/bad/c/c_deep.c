#define A x + x + x + x + x + x + x + x
#define B A + A + A + A + A + A + A + A
#define C B + B + B + B + B + B + B + B
int run(void) {
  int x = 1;
  return C + C + C + C + C + C + C + C;
}
