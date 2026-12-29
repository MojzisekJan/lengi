/* An error in a line that is too long for a report, with tabs and letters of several bytes. */
#include <stdlib.h>
#include <string.h>
int main(void) {
	int *p = malloc(4); const char *s = "ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 ž€😀 "; p[strlen(s) / 50] = 1; const char *t = "čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka čárka "; return s == t;
	free(p);
}
