#ifndef LIBC_MIN_H_
#define LIBC_MIN_H_

#include <stdarg.h>

void bm_vformat(void (*out)(char), const char *fmt, va_list ap);

#endif /* LIBC_MIN_H_ */
