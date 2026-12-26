/* `strncpy` leaves out the zero byte, and `strlen` goes on in the next field. */
#include <string.h>
struct user { int id; char name[4]; char rest[8]; };
static struct user u;
int run(void) {
  strncpy(u.name, "peter", sizeof u.name);
  strcpy(u.rest, "xyz");
  return (int)strlen(u.name);
}
