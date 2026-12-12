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

#include "vesc_c_if.h"
#include <string.h>

HEADER

// The compiler's LispBM headers declare firmware internals a library cannot
// link to. Their guards keep them out, and what the compiler uses is defined
// below on top of VESC_IF.
#define EXTENSIONS_H_
#define HEAP_H_
#define ENV_H_
#define SYMTAB_H_
#define _LISPBM_MEMORY_H_
#define LBM_DYN_LIB_H_
#define LBM_USE_BYTECODE
#define LBM_USE_BC_LITE

#include "lbm_defines.h"
#include "lbm_bc_format.h"

static inline lbm_type lbm_type_of(lbm_value x) {
	return (x & LBM_PTR_BIT) ? (x & LBM_PTR_TYPE_MASK) : (x & LBM_VAL_TYPE_MASK);
}
static inline bool lbm_is_cons(lbm_value x) { return (x & (LBM_CONS_TYPE_MASK | LBM_PTR_BIT)) == LBM_EXACT_CONS_MASK; }
static inline bool lbm_is_symbol(lbm_value x) { return !(x & LBM_LOW_RESERVED_BITS); }
static inline bool lbm_is_symbol_nil(lbm_value x) { return !x; }
static inline bool lbm_is_symbol_merror(lbm_value x) { return x == ENC_SYM_MERROR; }
static inline lbm_uint lbm_dec_sym(lbm_value x) { return x >> LBM_VAL_SHIFT; }
static inline lbm_int lbm_dec_i(lbm_value x) { return (lbm_int)x >> LBM_VAL_SHIFT; }
static inline lbm_value lbm_enc_i(lbm_int x) { return ((lbm_uint)x << LBM_VAL_SHIFT) | LBM_TYPE_I; }

#define lbm_car(x)							VESC_IF->lbm_car(x)
#define lbm_cdr(x)							VESC_IF->lbm_cdr(x)
#define lbm_cons(a, b)						VESC_IF->lbm_cons(a, b)
#define lbm_malloc(n)						VESC_IF->malloc(n)
#define lbm_free(p)							VESC_IF->free(p)
#define lbm_get_symbol_by_name				VESC_IF->lbm_get_symbol_by_name
#define lbm_add_extension					VESC_IF->lbm_add_extension
#define lbm_heap_allocate_array				VESC_IF->lbm_create_byte_array
#define lbm_heap_allocate_lisp_array		VESC_IF->lbm_create_lisp_array
#define lbm_global_env_lookup				VESC_IF->lbm_global_env_lookup
#define lbm_get_name_by_symbol				VESC_IF->lbm_get_name_by_symbol
#define lbm_dyn_lib_find					VESC_IF->lbm_dyn_lib_find

// newlib's strstr is 1.4 KB, and this one only searches short strings
static const char *lib_strstr(const char *s, const char *w) {
	size_t n = strlen(w);
	for (; *s; s++) {
		if (strncmp(s, w, n) == 0) {
			return s;
		}
	}
	return NULL;
}
#define strstr lib_strstr

static inline bool lbm_is_closure(lbm_value x) { return lbm_is_cons(x) && lbm_car(x) == ENC_SYM_CLOSURE; }

#include "bc_lite_extensions.c"

INIT_FUN(lib_info *info) {
	INIT_START
	(void)info;

	// The compiler writes symbol IDs and bytecode of the LispBM it was built with
	if (VESC_IF->lbm_bc_format != LBM_BC_FORMAT_VERSION) {
		return false;
	}

	// Library extensions must start with ext-
	lbm_add_extension("ext-bc-lite-compile", ext_bc_lite_compile);
	lbm_add_extension("ext-bc-lite-compile-reason", ext_bc_lite_compile_reason);
	return true;
}
