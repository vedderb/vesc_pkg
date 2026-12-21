// SPDX-License-Identifier: GPL-3.0-or-later
// Free-shaft measurement of the flux map for the saturation model of the motor
// configuration, foc_sat_iq, foc_sat_ik, foc_sat_id, foc_sat_ix and foc_sat_ixx,
// on the raw drive: one run aligns the rotor and drives triangles of current
// along a ray from the q axis toward negative d.
#ifndef SAT_MODEL_H_
#define SAT_MODEL_H_

#include <stdbool.h>

#define SAT_BINS 16
// Samples for the align current to decay before the integration
#define SAT_SETTLE 30
// Samples of the trace of a run
#define SAT_TRACE_CH 5

// Sums over the samples of one bin of the current. k is the sample from the
// start of the integration, for the drift, and disp the displacement of the
// rotor up to a scale, for the motion.
typedef struct {
	float id, iq, psi_d, psi_q, k, disp;
	int n;
} sat_bin_t;

// One run. Angles are electrical radians. The rotor frame is that of the d
// axis at position, where the alignment turns it.
typedef struct {
	float dt; // Time between V0 samples
	float voltage; // Most voltage, which the drive may update before each sample
	float dead; // Voltage that the dead time takes, as the firmware has it
	float ld, lq, pm, r;
	float ud, uq; // Unit vector of the current along the ray, d and q, with uq >= 0
	float peak; // Of the triangles
	float align; // Align current, which sat_begin limits to what the voltage and the reluctance torque allow
	// The align current comes up at from while it turns to via, and then turns
	// to position. With side 1 or -1 it comes to position turning that way over
	// at least 30 degrees, so that friction holds the rotor behind by as much
	// each time, and straight with side 0.
	float position, from, via, side;
	float order; // 1 for the positive triangle first, -1 for the negative one
	float hold; // Seconds that the align current holds the rotor
	float swing; // Seconds at the end of the hold over which the swing of the rotor is measured, 0 for none
	// The negative triangles have the d current turned around as well, which
	// measures positive d current, rather than the ray mirrored at the d axis
	bool opposite;
	int bins; // Bins of the current, up to SAT_BINS
	int min_ramp; // Fewest samples of each ramp
	// Every few samples of the run as (reference along the ray, current along
	// and across it, flux along it and displacement), up to trace_len, when set
	float (*trace)[SAT_TRACE_CH];
	int trace_len;
} sat_setup_t;

// Sums of the measurement of the swing of the rotor at the end of the hold, see sat_swing
typedef struct {
	int n0, n, m;
	float v0, psi, vq, iq, t, p, tt, pp, tp;
} sat_swing_t;

typedef struct {
	int stage, tick, k, n_up, n_turn[2], n_hold, n_ramp, n_end, n_bins;
	float turn[3], pc, ps;
	float dt, r, ld, lq, pm, voltage, dead, align, peak, step, ud, uq, from, via, order, kp, ki, int_a, int_b, gain;
	float last_vd, last_vq, last_id, last_iq, psi_d, psi_q, vel, disp, disp_max, i_max, duty;
	bool opposite;
	// The alignment holds the rotor until the thread clears this, see sat_waiting
	volatile bool lock;
	sat_swing_t swing;
	float (*trace)[SAT_TRACE_CH];
	int trace_len, trace_step, trace_n;
	sat_bin_t bins[4][SAT_BINS];
} sat_run_t;

// The mean of the rising and the falling current of a bin, per polarity
typedef struct {
	float id, iq, psi_d, psi_q, k, disp;
	bool ok;
} sat_point_t;

// The points of a run. n, psi_d, psi_q and disp are where it ended.
typedef struct {
	sat_point_t pt[2][SAT_BINS];
	float peak, disp_max, ramp_ms, n, psi_d, psi_q, disp;
} sat_ray_t;

typedef enum {
	SAT_MEASURING,
	SAT_COMPLETE,
	SAT_FAILED
} sat_result;

// Call before enabling the bridge. False when the voltage or the align current
// is too low for the setup.
bool sat_begin(sat_run_t *r, const sat_setup_t *s);
// The V0 samples of the run, without the wait of a lock
int sat_samples(const sat_run_t *r);
// At each V0 sample: ia, ib the phase currents and va, vb the voltage in force
// at the sample, alpha and beta, and the voltage of the next period.
sat_result sat_step(sat_run_t *r, float ia, float ib, float va, float vb, float *alpha, float *beta);
// True while the alignment of a run with lock set holds the rotor for it
bool sat_waiting(const sat_run_t *r);
// The amplitude of the swing of the rotor at the end of the hold, in radians
float sat_swing(const sat_run_t *r);
// With the bridge off, the points of the completed run
void sat_add(const sat_run_t *r, sat_ray_t *t);
// The least squares sums of the scale of the motion from a run along the q axis
void sat_motion_add(const sat_ray_t *t, float *rw, float *ww);
// Point b of polarity pol, corrected for the motion with the scale k: id, iq,
// psi_d and psi_q, with psi_d the change from the magnet flux. False when it
// has no point.
bool sat_point(const sat_ray_t *t, int pol, int b, float pm, float k, float *v);

#endif
