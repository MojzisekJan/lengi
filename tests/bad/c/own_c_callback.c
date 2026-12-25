typedef int (*visit)(long, long);
int run(void *f) { return ((visit)f)(1, 2); }
