#include <stdio.h>

/* glibc's headers say __GLIBC__, musl's say nothing. */
int hello_is_glibc(void) {
#ifdef __GLIBC__
    return 1;
#else
    return 0;
#endif
}
