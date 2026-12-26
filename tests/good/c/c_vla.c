// Arrays of variable length: with rows, in types, and as parameters.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define P(x) printf("%s %ld\n", #x, (long)(x))

static int sum(int n, int m, int a[n][m]) {
  int t = 0;
  for (int i = 0; i < n; i++)
    for (int j = 0; j < m; j++) t += a[i][j] * (i + 1);
  return t;
}

static void product(int n, double a[n][n], double (*b)[n], double c[][n]) {
  for (int i = 0; i < n; i++)
    for (int j = 0; j < n; j++) {
      c[i][j] = 0;
      for (int k = 0; k < n; k++) c[i][j] += a[i][k] * b[k][j];
    }
}

static int cube(int a, int b, int c, int x[a][b][c]) {
  x[1][2][3] = 5;
  int (*p)[c] = x[1];
  return p[2][3] * 1000 + (int)(sizeof(x[0]) + sizeof(*x[0]) + (&x[1] - &x[0]) + (&x[1][2] - x[1]));
}

static int rowSize(int n, int (*row)[n]) { n = 9; return sizeof(*row); }

void c_vla(void) {
  int fixed[2][3] = { { 1, 2, 3 }, { 4, 5, 6 } };
  P(sum(2, 3, fixed));
  P(rowSize(3, fixed));
  int n = 3, m = 4;
  int v[n][m];
  for (int i = 0; i < n; i++)
    for (int j = 0; j < m; j++) v[i][j] = i * j;
  P(sum(n, m, v));
  m = 9;                        // the sizes stay
  P(sizeof v);
  P(sizeof v[1]);
  P(v[2][3]);
  P(*(*(v + 1) + 2));
  double a[2][2] = { { 1, 2 }, { 3, 4 } }, c[2][2];
  product(2, a, a, c);
  P(c[1][0]);
  int z[2][n][4];
  memset(z, 0, sizeof z);
  P(cube(2, 3, 4, z));
  P(z[1][2][3]);
  int (*rows)[n] = malloc(sizeof(int[4][n]));
  rows[3][2] = 6;
  rows++;
  P(rows[2][2]);
  free(rows - 1);

  typedef int Row[n];
  int b[n];
  n = 7;
  Row r;
  __typeof__(b) s;
  P(sizeof(Row));
  P(sizeof r);
  P(sizeof s);
  P(sizeof(*&b));
  P(sizeof(char[n++]));
  P(n);
}
