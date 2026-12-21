// SPDX-License-Identifier: GPL-3.0-or-later
// The functions of the firmware's utils_math.c that the calibrations use, and
// sinf and cosf, as those of the C library use tables that a lib cannot reach.
// c_libs/utils has the tables of the estimator.
#include "utils_math.h"

void utils_fast_sincos_call(float angle, float *sin, float *cos) {
	utils_fast_sincos_better(angle, sin, cos);
}

float utils_fast_atan2_call(float y, float x) {
	return utils_fast_atan2(y, x);
}

void utils_norm_angle_rad_call(float *angle) {
	utils_norm_angle_rad(angle);
}

bool utils_saturate_vector_2d_call(float *x, float *y, float max) {
	return utils_saturate_vector_2d(x, y, max);
}

// Within 1e-7 of the sine for angles of a few turns. The angle is folded
// into [-pi/2, pi/2], where the series to the eleventh power is enough.
float sinf(float x) {
	utils_norm_angle_rad(&x);
	if (x > .5f * (float)M_PI) {
		x = (float)M_PI - x;
	} else if (x < -.5f * (float)M_PI) {
		x = -(float)M_PI - x;
	}
	float xx = x * x;
	return x * (1.f + xx * (-1.f / 6.f + xx * (1.f / 120.f + xx * (-1.f / 5040.f +
			xx * (1.f / 362880.f + xx * (-1.f / 39916800.f))))));
}

float cosf(float x) {
	return sinf(x + .5f * (float)M_PI);
}
