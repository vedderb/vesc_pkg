// SPDX-License-Identifier: GPL-3.0-or-later
// The part of the firmware's foc_math.h that the estimator uses
#ifndef FOC_MATH_H_
#define FOC_MATH_H_

#include "utils_math.h"

#if defined(__GNUC__) && !defined(__clang__)
#define FOC_NOIPA __attribute__((noipa))
#else
#define FOC_NOIPA
#endif

// Constants that the firmware keeps in memory, so that the interrupt loads
// them instead of building them
typedef struct {
	float pi, two_pi, neg_two_pi, one_by_sqrt3, sqrt3_by_2, sqrt3, dof_p20, flux_cop_k;
} foc_consts_t;

static const foc_consts_t g_foc_k = {
	.pi = (float)M_PI,
	.two_pi = (float)(2.0 * M_PI),
	.neg_two_pi = (float)(-2.0 * M_PI),
	.one_by_sqrt3 = (float)ONE_BY_SQRT3,
	.sqrt3_by_2 = (float)SQRT3_BY_2,
	.sqrt3 = (float)(2.0 * SQRT3_BY_2),
	.dof_p20 = .20f,
	.flux_cop_k = .7f,
};

#endif
