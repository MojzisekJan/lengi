/* Only the smallest value of the type of the division itself is a problem. */
long long wide(int a, int b) { return (long long)a / b; }
int narrow(short a, short b) { return a / b; }
unsigned plain(unsigned a, unsigned b) { return a / b + a % b; }
int next(int a, int b) { return (a + 1) / b + (a + 1) % b; }
