int run(void) {
  int n = 3, m = 4, a[n][m];
  for (int i = 0; i < n; i++)
    for (int j = 0; j < m; j++) a[i][j] = i;
  return a[n][0];
}
