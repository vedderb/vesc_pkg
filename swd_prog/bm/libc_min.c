/*
	Copyright 2026 Benjamin Vedder	benjamin@vedder.se

	This file is part of the VESC firmware.

	The VESC firmware is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    The VESC firmware is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <http://www.gnu.org/licenses/>.
    */

// Newlib's versions of these use absolute addresses of its tables, which
// do not work as the lib runs in place, so they are replaced here.

#include "general.h"
#include "libc_min.h"

static int lower(int c) {
	return (c >= 'A' && c <= 'Z') ? c + 32 : c;
}

int strncasecmp(const char *a, const char *b, size_t n) {
	for (;n;n--, a++, b++) {
		int d = lower(*a) - lower(*b);
		if (d || !*a) {
			return d;
		}
	}
	return 0;
}

unsigned long strtoul(const char *s, char **end, int base) {
	unsigned long v = 0;

	while (*s == ' ') {
		s++;
	}

	if ((base == 0 || base == 16) && s[0] == '0' && lower(s[1]) == 'x') {
		s += 2;
		base = 16;
	} else if (base == 0) {
		base = 10;
	}

	for (;;s++) {
		int c = lower(*s);
		int d = (c >= '0' && c <= '9') ? c - '0' : (c >= 'a' && c <= 'z') ? c - 'a' + 10 : 99;
		if (d >= base) {
			break;
		}
		v = v * base + d;
	}

	if (end) {
		*end = (char*)s;
	}

	return v;
}

long strtol(const char *s, char **end, int base) {
	while (*s == ' ') {
		s++;
	}

	if (*s == '-') {
		return -(long)strtoul(s + 1, end, base);
	}

	return strtoul(s, end, base);
}

// Supports the formats the target code uses: %[0][width][l]d/u/x/X/s/c and %%.
void bm_vformat(void (*out)(char), const char *fmt, va_list ap) {
	for (;*fmt;fmt++) {
		if (*fmt != '%') {
			out(*fmt);
			continue;
		}

		fmt++;
		char pad = ' ';
		int width = 0;

		if (*fmt == '0') {
			pad = '0';
			fmt++;
		}

		while (*fmt >= '0' && *fmt <= '9') {
			width = width * 10 + *fmt++ - '0';
		}

		while (*fmt == 'l' || *fmt == 'h' || *fmt == 'z') {
			fmt++;
		}

		char buf[12];
		int len = 0;
		const char *str = buf;

		switch (*fmt) {
		case 'd':
		case 'u':
		case 'x':
		case 'X': {
			unsigned int v = va_arg(ap, unsigned int);
			bool neg = *fmt == 'd' && (int)v < 0;
			unsigned int base = (*fmt == 'x' || *fmt == 'X') ? 16 : 10;
			const char *digits = *fmt == 'X' ? "0123456789ABCDEF" : "0123456789abcdef";

			if (neg) {
				v = -v;
			}

			do {
				buf[sizeof(buf) - 1 - len++] = digits[v % base];
				v /= base;
			} while (v);

			if (neg) {
				if (pad == '0') {
					out('-');
					width--;
				} else {
					buf[sizeof(buf) - 1 - len++] = '-';
				}
			}

			str = buf + sizeof(buf) - len;
		} break;

		case 's':
			str = va_arg(ap, const char*);
			len = strlen(str);
			break;

		case 'c':
			buf[0] = va_arg(ap, int);
			len = 1;
			break;

		case '%':
			buf[0] = '%';
			len = 1;
			break;

		default:
			return;
		}

		for (;width > len;width--) {
			out(pad);
		}

		for (int i = 0;i < len;i++) {
			out(str[i]);
		}
	}
}
