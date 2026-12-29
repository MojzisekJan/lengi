/* The first file that a program opens has the number 3. */
#include <fcntl.h>
int main(void) { return open("/dev/null", O_RDONLY) == 3 ? 0 : 7; }
