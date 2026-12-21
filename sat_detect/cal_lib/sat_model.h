// SPDX-License-Identifier: GPL-3.0-or-later
// Free-shaft measurement for the saturation model of the motor configuration,
// foc_sat_iq, foc_sat_ik, foc_sat_id, foc_sat_ix and foc_sat_ixx.
#ifndef SAT_MODEL_H_
#define SAT_MODEL_H_

#include <stdbool.h>

// Rays of current from the q axis toward negative d: 0, 45 and 90 degrees.
// The negative polarity mirrors the ray at the d axis.
#define SAT_RAYS 3
#define SAT_BINS 8

// Sums over the samples of one bin of the current. k is the sample from the
// start of the integration, for the drift, and disp the displacement of the
// rotor up to a scale, for the motion.
typedef struct {
	float id, iq, psi_d, psi_q, k, disp;
	int n;
} sat_bin_t;

// One ray: alignment, then triangles of current along it
typedef struct {
	int ray, stage, tick, k, n_align, n_hold, n_ramp, n_end;
	float dt, r, ld, lq, pm, voltage, dead, align, peak, step, ud, uq, kp, ki, int_a, int_b, gain;
	float last_par, last_vd, last_vq, last_id, last_iq, psi_d, psi_q, vel, disp, disp_max, i_max;
	sat_bin_t bins[4][SAT_BINS];
} sat_run_t;

// The mean of the rising and the falling current of a bin, per polarity
typedef struct {
	float id, iq, psi_d, psi_q, k, disp;
	bool ok;
} sat_point_t;

// n, psi_d, psi_q and disp are where the run ended
typedef struct {
	sat_point_t pt[2][SAT_BINS];
	float peak, disp_max, ramp_ms, n, psi_d, psi_q, disp;
} sat_ray_t;

typedef struct {
	sat_ray_t ray[SAT_RAYS];
	// Least squares sums of the scale of the motion, see sat_add
	float rw, ww;
} sat_map_t;

typedef enum {
	SAT_MEASURING,
	SAT_COMPLETE,
	SAT_FAILED
} sat_result;

// Call once for each ray before enabling the bridge. dt is the time between V0
// samples, and dead the voltage that the dead time takes, as the firmware has it.
bool sat_begin(sat_run_t *r, int ray, float dt, float current, float voltage,
		float dead, float ld, float lq, float pm, float resistance);
// ia, ib, va, vb as for foc_flux_step. The rotor is aligned with its d axis on phase A.
sat_result sat_step(sat_run_t *r, float ia, float ib, float va, float vb, float *alpha, float *beta);
// With the bridge off, adds the completed run to the map
void sat_add(const sat_run_t *r, sat_map_t *m);
// The scale of the displacement to the q axis flux of the motion, from the q axis ray
float sat_motion(const sat_map_t *m);
// Point b of polarity pol of ray j, corrected for the motion with the scale k:
// id, iq, psi_d and psi_q, with psi_d the change from the magnet flux. False
// when it has no point.
bool sat_point(const sat_map_t *m, int j, int pol, int b, float pm, float k, float *v);

#endif
