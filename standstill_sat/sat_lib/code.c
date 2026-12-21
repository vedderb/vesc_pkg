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
#include "raw_drive.h"
#include "sat_model.h"
#include "utils_math.h"
#include <math.h>

HEADER

#define MAX_DIRS			10
#define TRACE_LEN			200		// Samples of the trace of the first run on the q axis, decimated to fit
#define MAX_REPS_LOG		12		// Repeats whose polarity difference on the q axis is kept, see rep_t
#define LOCK_TIME			60		// Longest seconds that the align current holds the rotor while it is being locked
#define HOLD_TIME			1.0		// Seconds that the align current holds the rotor before each run
#define SWING_TIME			0.3		// The last part of the hold, over which the swing of the rotor is measured
// Of the current limit, so that the current that runs ahead of the ramps stays below the drive limit
#define PEAK_LIMIT			0.85
#define DRIVE_LIMIT			0.96

enum {
	STATE_IDLE = 0,
	STATE_START,
	STATE_RUNNING,
	STATE_DONE,
	STATE_LOCK,
	STATE_STOPPED = -1,
	STATE_FAULT = -2,
	STATE_TIMEOUT = -3,
	STATE_NO_FIRMWARE = -4,
	STATE_NO_VOLTAGE = -5,
	// -6 is the failed resistance measurement of the script
	STATE_LOCK_TIMEOUT = -7,
	STATE_LIMIT = -8,
	STATE_NOT_IDLE = -9,
	STATE_TIMING = -10,
	STATE_CONFIG = -11,
};

// Totals of the runs at one angle: per polarity and bin the sums of the points of each run, as id, iq, psi-d
// and psi-q corrected for the motion and psi-d and psi-q without that. The angle is from the q axis towards
// negative d, and the negative polarity turns the current around.
typedef struct {
	float sum[2][SAT_BINS][6];
	uint8_t n[2][SAT_BINS];
	float angle, target, peak, ramp, drift_par, drift_perp, duty, disp_max, swing;
} dir_t;

/*
 * The difference of the d axis flux on the q axis between the positive and the negative polarity in one repeat
 * for each bin, corrected for the motion. By symmetry the flux is the same, so the difference is an error, and
 * over the repeats it shows whether it follows the triangle order, the side of the alignment or the rotor
 * position.
 */
typedef struct {
	float psi_d[SAT_BINS];
} rep_t;

typedef struct {
	float current, current_d, i_align, t_ramp, dead_us, limit;
	// The order of the triangles: 1 positive first, -1 negative first and 0 alternating between the repeats,
	// so that the errors that follow the order rather than the current cancel
	float order;
	// The rotor is locked during the first alignment, see sat_waiting
	bool locked;
	int n_dirs, repeats, motor;
	float res, pm, k_motion, align_phase;
	// The least squares sums of the motion fit, see sat_motion_add
	float motion_rw, motion_ww;
	// The resistance from the start arguments, or 0 for the one in the configuration
	float res_arg;
	float alpha, beta;

	rd_t rd;
	sat_run_t run;
	sat_ray_t ray;
	// Allocated for the number of angles, as it is the most of the memory
	dir_t *dir;
	int n_alloc;

	// The first run on the q axis, see sat_setup_t. Without memory for it there is no trace.
	float (*trace)[SAT_TRACE_CH];
	int trace_n, trace_step;

	// The first MAX_REPS_LOG repeats, without memory for them none
	rep_t *reps;
	int reps_n;

	volatile int state;
	volatile int runs;
	lib_thread thread;
} data;

/*
 * The rotor position of each repeat in electrical degrees. The slots, cogging and differences between the
 * phases make the measurement depend on the position, most of all as its 1st, 2nd, 6th and 12th harmonic.
 * n positions evenly over a turn cancel a harmonic unless n divides it, so all four unless n divides 12.
 * For those n the positions combine groups that cancel some each: two positions 90 degrees apart the 2nd
 * and the 6th, 165 apart the 12th, three positions 100 apart the 6th and the 12th, 130 apart the 12th, 120
 * apart the 1st and the 2nd, and two positions 30 apart the 6th and 15 apart the 12th. What is left, as a
 * part of what one position has:
 *
 * n = 2:  0 and 100, the 1st 0.64, the 2nd 0.17, the 6th and 12th 0.5 each, against 1 of the 2nd, 6th and
 *         12th evenly
 * n = 3:  0, 100 and 200, the 1st 0.22 and the 2nd 0.29, against 1 of the 6th and 12th evenly
 * n = 4:  0 and 90 with 0 and 165, the 1st 0.09, against 1 of the 12th evenly
 * n = 6:  0 and 90 with 0, 130 and 260, the 1st 0.07, against 1 of the 6th and 12th evenly
 * n = 12: 0, 120 and 240 with 0 and 30 and with 0 and 15, nothing, against 1 of the 12th evenly
 */
static float position(int k, int n) {
	switch (n) {
	case 2:
	case 3: return 100.0 * k;
	case 4: return 90.0 * (k & 1) + 165.0 * (k >> 1);
	case 6: return 90.0 * (k & 1) + 130.0 * (k >> 1);
	case 12: return 120.0 * (k % 3) + 30.0 * ((k / 3) & 1) + 15.0 * (k / 6);
	default: return 360.0 * (float)k / (float)n;
	}
}

// Each repeat comes to the alignment from the other side, see sat_setup_t, and with the order alternating the
// order changes with the side, so that an even number of repeats cancels both. A locked rotor stays at the
// position of the first alignment.
static float rep_order(const data *d, int rep) {
	return d->order != 0.0 ? d->order : ((rep & 1) ? -1.0 : 1.0);
}
static float rep_side(const data *d, int rep) {
	return d->locked ? 0.0 : ((rep & 1) ? -1.0 : 1.0);
}
static float rep_position(const data *d, int rep) {
	return d->locked ? 0.0 : position(rep, d->repeats);
}

// In the ADC interrupt, at each V0 and V7 sample. The ramps swing the bus, and the firmware keeps it within
// its input voltage limits.
static int drive(void *arg, const foc_raw_sample_t *x) {
	data *d = arg;
	float alpha, beta;
	int code = rd_check(&d->rd, x, DRIVE_LIMIT * d->limit, false, &alpha, &beta);
	if (code != FOC_RAW_RUNNING) {
		return code;
	}
	// V7 writes its pending half before reducing the last scan
	if (!x->v7) {
		d->run.voltage = .94f * d->rd.span * x->v_bus;
		sat_result result = sat_step(&d->run, alpha, beta, x->applied[0], x->applied[1], &d->alpha, &d->beta);
		if (result != SAT_MEASURING) {
			return result == SAT_COMPLETE ? FOC_RAW_DONE : RD_FAIL(CODE_CONFIG);
		}
	}
	return rd_set(&d->rd, d->alpha, d->beta, x->v_bus, 0) ? FOC_RAW_RUNNING : FOC_RAW_LIMIT;
}

static int state_of(unsigned code, bool lock) {
	switch (code) {
	case CODE_ABORTED: return STATE_STOPPED;
	case CODE_FAULT: return STATE_FAULT;
	case CODE_TIMEOUT: return lock ? STATE_LOCK_TIMEOUT : STATE_TIMEOUT;
	case CODE_NO_FIRMWARE: return STATE_NO_FIRMWARE;
	case CODE_LIMIT: return STATE_LIMIT;
	case CODE_NOT_IDLE: return STATE_NOT_IDLE;
	case CODE_TIMING: return STATE_TIMING;
	default: return STATE_CONFIG;
	}
}

/*
 * Adds the points of the run to the totals of its angle, corrected for the motion with the scale fitted from
 * the runs on the q axis so far, which come first in each repeat, and without the correction.
 */
static void add_run(data *d, dir_t *a, int rep) {
	sat_ray_t *t = &d->ray;
	sat_add(&d->run, t);
	// On a locked rotor the polarities differ only by other errors, which the fit would take as motion
	if (a->angle == 0.0 && !d->locked) {
		sat_motion_add(t, &d->motion_rw, &d->motion_ww);
		d->k_motion = d->motion_ww > 0.0 ? d->motion_rw / d->motion_ww : 0.0;
	}
	rep_t *entry = a->angle == 0.0 && d->reps && rep < MAX_REPS_LOG ? &d->reps[rep] : 0;
	for (int b = 0; b < SAT_BINS; b++) {
		float v[2][4];
		bool ok[2];
		for (int pol = 0; pol < 2; pol++) {
			float raw[4];
			ok[pol] = sat_point(t, pol, b, d->pm, d->k_motion, v[pol]) && sat_point(t, pol, b, d->pm, 0.0, raw);
			if (!ok[pol]) {
				continue;
			}
			float *s = a->sum[pol][b];
			for (int i = 0; i < 4; i++) {
				s[i] += v[pol][i];
			}
			s[4] += raw[2];
			s[5] += raw[3];
			a->n[pol][b]++;
		}
		if (entry) {
			entry->psi_d[b] = ok[0] && ok[1] ? v[0][2] - v[1][2] : NAN;
		}
	}
	if (entry) {
		d->reps_n = rep + 1;
	}
	// The flux at the end of the run, where the current is back at zero, along the current and across it
	float sn = sinf(a->angle * (M_PI / 180.0)), cs = cosf(a->angle * (M_PI / 180.0));
	a->peak = fmaxf(a->peak, t->peak);
	a->ramp = t->ramp_ms * 1e-3;
	a->drift_par = fmaxf(a->drift_par, fabsf(cs * t->psi_q - sn * t->psi_d));
	a->drift_perp = fmaxf(a->drift_perp, fabsf(cs * t->psi_d + sn * t->psi_q));
	a->duty = fmaxf(a->duty, d->run.duty);
	a->disp_max = fmaxf(a->disp_max, t->disp_max);
	a->swing = fmaxf(a->swing, RAD2DEG_f(sat_swing(&d->run)));
}

static int measure(data *d) {
	VESC_IF->mc_select_motor_thread(d->motor);
	unsigned code = rd_prepare(&d->rd, 0.0);
	if (code) {
		return state_of(code, false);
	}
	const foc_raw_info_t *info = &d->rd.info;
	float bus = d->rd.bus;

	d->res = d->res_arg > 0.0 ? d->res_arg : VESC_IF->get_cfg_float(CFG_PARAM_foc_motor_r);
	d->pm = VESC_IF->get_cfg_float(CFG_PARAM_foc_motor_flux_linkage);
	d->k_motion = 0.0;
	d->motion_rw = 0.0;
	d->motion_ww = 0.0;
	d->reps_n = 0;
	d->trace_n = 0;
	// The raw drive takes the limit for both directions
	d->rd.abs_max = VESC_IF->get_cfg_float(CFG_PARAM_l_abs_current_max);
	d->limit = fminf(fminf(VESC_IF->get_cfg_float(CFG_PARAM_l_current_max),
			-VESC_IF->get_cfg_float(CFG_PARAM_l_current_min)), d->rd.abs_max);
	const float i_max = fminf(d->current, PEAK_LIMIT * d->limit);
	const float i_d_max = fminf(d->current_d, PEAK_LIMIT * d->limit);

	// Angles evenly from the q axis to the negative d axis. The current is at most i_max, and its d
	// component at most i_d_max.
	for (int j = 0; j < d->n_dirs; j++) {
		dir_t *a = &d->dir[j];
		*a = (dir_t){0};
		a->angle = d->n_dirs > 1 ? 90.0 * (float)j / (float)(d->n_dirs - 1) : 0.0;
		const float s = sinf(a->angle * (M_PI / 180.0));
		a->target = s * i_max > i_d_max ? i_d_max / s : i_max;
	}

	d->runs = 0;
	d->align_phase = 0.0;
	bool lock = d->locked;
	// The ramps are as fast as the voltage allows, and at least as long as asked
	int min_ramp = (int)(d->t_ramp / info->dt + 0.5);
	for (int rep = 0; rep < d->repeats; rep++) {
		// Each repeat at another rotor position, which averages the slotting, cogging and the phases, see
		// position, and approached from the other side, which cancels the friction, see sat_setup_t
		const float phase = rep_position(d, rep) * (M_PI / 180.0);
		for (int j = 0; j < d->n_dirs; j++) {
			dir_t *a = &d->dir[j];
			if (!(a->target > 0.0)) {
				continue;
			}
			const float u = a->angle * (M_PI / 180.0);
			sat_setup_t setup = {.dt = info->dt, .voltage = .94f * d->rd.span * bus,
					.dead = d->dead_us * 1e-6 * (2.0 / info->dt) * (2.0 / 3.0) * bus, .ld = info->ld, .lq = info->lq,
					.pm = d->pm, .r = d->res, .ud = -sinf(u), .uq = cosf(u), .peak = a->target, .align = d->i_align,
					.position = phase, .from = d->align_phase, .via = d->align_phase, .side = rep_side(d, rep),
					.order = rep_order(d, rep), .hold = HOLD_TIME, .swing = SWING_TIME, .opposite = true,
					.bins = SAT_BINS, .min_ramp = min_ramp > 8 ? min_ramp : 8,
					.trace = rep == 0 && j == 0 ? d->trace : 0, .trace_len = TRACE_LEN};
			if (!sat_begin(&d->run, &setup)) {
				return STATE_NO_VOLTAGE;
			}
			d->run.lock = lock;
			uint32_t finish = (2 * sat_samples(&d->run) + 300 * d->rd.samples_ms) +
					(lock ? LOCK_TIME * 1000 * d->rd.samples_ms : 0);
			if (!rd_execute(&d->rd, drive, d, d->limit, finish, true)) {
				return state_of(d->rd.error, lock);
			}
			lock = false;
			d->align_phase = phase;
			if (setup.trace) {
				d->trace_n = d->run.trace_n;
				d->trace_step = d->run.trace_step;
			}
			add_run(d, a, rep);
			d->runs++;
		}
	}
	return STATE_DONE;
}

static void thd(void *arg) {
	data *d = (data*)arg;

	while (!VESC_IF->should_terminate()) {
		if (d->state == STATE_START) {
			d->state = STATE_RUNNING;
			d->state = measure(d);
		}
		VESC_IF->sleep_ms(10);
	}
}

static bool busy(const data *d) {
	return d->state == STATE_START || d->state == STATE_RUNNING;
}

static lbm_value ext_start(lbm_value *args, lbm_uint argn) {
	data *d = (data*)ARG;

	if (argn < 2 || argn > 10) {
		VESC_IF->lbm_set_error_reason("Format: (ext-sat-start current current-d optAngles optRampMs optAlignCurrent optRepeats optDeadTimeUs optRes optOrder optLocked)");
		return VESC_IF->lbm_enc_sym_eerror;
	}

	for (lbm_uint i = 0;i < argn;i++) {
		if (!VESC_IF->lbm_is_number(args[i])) {
			return VESC_IF->lbm_enc_sym_terror;
		}
	}

	if (busy(d)) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	int n_dirs = argn > 2 ? VESC_IF->lbm_dec_as_i32(args[2]) : 7;
	n_dirs = n_dirs < 1 ? 1 : (n_dirs > MAX_DIRS ? MAX_DIRS : n_dirs);

	if (n_dirs > d->n_alloc) {
		// The results of the last measurement go with the memory
		d->n_dirs = 0;
		if (d->dir) {
			VESC_IF->free(d->dir);
		}
		d->n_alloc = 0;
		d->dir = VESC_IF->malloc(n_dirs * sizeof(dir_t));
		if (!d->dir) {
			return VESC_IF->lbm_enc_sym_merror;
		}
		d->n_alloc = n_dirs;
	}
	d->n_dirs = n_dirs;

	if (!d->trace) {
		d->trace = VESC_IF->malloc(TRACE_LEN * sizeof(*d->trace));
	}
	if (!d->reps) {
		d->reps = VESC_IF->malloc(MAX_REPS_LOG * sizeof(rep_t));
	}

	d->current = fmaxf(VESC_IF->lbm_dec_as_float(args[0]), 0.0);
	d->current_d = fmaxf(VESC_IF->lbm_dec_as_float(args[1]), 0.0);

	d->t_ramp = (argn > 3 ? VESC_IF->lbm_dec_as_float(args[3]) : 0.0) * 1e-3;
	d->i_align = fmaxf(argn > 4 ? VESC_IF->lbm_dec_as_float(args[4]) : 0.25 * fmaxf(d->current, d->current_d), 0.0);

	int repeats = argn > 5 ? VESC_IF->lbm_dec_as_i32(args[5]) : 5;
	d->repeats = repeats < 1 ? 1 : (repeats > 100 ? 100 : repeats);

	d->dead_us = fmaxf(argn > 6 ? VESC_IF->lbm_dec_as_float(args[6]) : 0.0, 0.0);
	d->res_arg = argn > 7 ? VESC_IF->lbm_dec_as_float(args[7]) : 0.0;
	const int order = argn > 8 ? VESC_IF->lbm_dec_as_i32(args[8]) : 0;
	d->order = order > 0 ? 1.0 : (order < 0 ? -1.0 : 0.0);
	d->locked = argn > 9 && VESC_IF->lbm_dec_as_i32(args[9]) != 0;

	const int motor = VESC_IF->mc_get_motor_thread();
	d->motor = motor > 0 ? motor : 1;
	d->rd.stop = false;
	d->state = STATE_START;

	return VESC_IF->lbm_enc_sym_true;
}

static lbm_value ext_stop(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	d->rd.stop = true;
	return VESC_IF->lbm_enc_sym_true;
}

static lbm_value ext_continue(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	d->run.lock = false;
	return VESC_IF->lbm_enc_sym_true;
}

static lbm_value ext_state(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	int state = d->state == STATE_RUNNING && sat_waiting(&d->run) ? STATE_LOCK : d->state;
	return VESC_IF->lbm_cons(VESC_IF->lbm_enc_i(state), VESC_IF->lbm_enc_i(d->runs));
}

static lbm_value float_list(const float *v, int n) {
	lbm_value res = VESC_IF->lbm_enc_sym_nil;
	for (int j = n - 1;j >= 0;j--) {
		res = VESC_IF->lbm_cons(VESC_IF->lbm_enc_float(v[j]), res);
	}
	return res;
}

/*
 * The point of one bin at one angle and polarity as (id iq psi-d psi-q n raw-psi-d raw-psi-q), in the frame
 * of the rotor and corrected for the motion. id and iq are the measured current, with the cross current that
 * the current controller leaves, as that moves the flux too. psi-d is the change of the d axis flux from the
 * magnet flux. n is the number of runs that measured the bin, and the result is nil when there were none. The
 * raw flux is the same without the motion correction, to see what the correction takes out.
 */
static lbm_value ext_result(lbm_value *args, lbm_uint argn) {
	data *d = (data*)ARG;

	if (argn != 3 || !VESC_IF->lbm_is_number(args[0]) || !VESC_IF->lbm_is_number(args[1]) ||
			!VESC_IF->lbm_is_number(args[2])) {
		return VESC_IF->lbm_enc_sym_eerror;
	}

	const int j = VESC_IF->lbm_dec_as_i32(args[0]);
	const int pol = VESC_IF->lbm_dec_as_i32(args[1]);
	const int b = VESC_IF->lbm_dec_as_i32(args[2]);
	if (j < 0 || j >= d->n_dirs || pol < 0 || pol > 1 || b < 0 || b >= SAT_BINS) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	const dir_t *a = &d->dir[j];
	const int n = a->n[pol][b];
	if (n == 0) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	const float *s = a->sum[pol][b];
	const float v[] = {s[0] / n, s[1] / n, s[2] / n, s[3] / n, n, s[4] / n, s[5] / n};
	return float_list(v, 7);
}

// (dt settle-time angles k-motion trace-length order repeats-logged locked why why-a why-b why-c). k-motion is
// signed: rotor motion toward the current gives it above zero, so below zero the polarities differ by something
// else. The why values tell which check stopped the run, see WHY_ in raw_drive.h.
static lbm_value ext_info(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	const rd_t *rd = &d->rd;
	const float v[] = {rd->info.dt, SAT_SETTLE * rd->info.dt, d->n_dirs, d->k_motion, d->trace_n, d->order, d->reps_n,
			d->locked, rd->why, rd->why_a, rd->why_b, rd->why_c};
	return float_list(v, 12);
}

// Repeat r as (position order side psi-d...), see rep_t, with the rotor position in electrical degrees and the
// difference of psi-d for each bin with the motion correction, nan where a polarity has no data, or nil
static lbm_value ext_rep(lbm_value *args, lbm_uint argn) {
	data *d = (data*)ARG;

	if (argn != 1 || !VESC_IF->lbm_is_number(args[0])) {
		return VESC_IF->lbm_enc_sym_eerror;
	}

	const int r = VESC_IF->lbm_dec_as_i32(args[0]);
	if (r < 0 || r >= d->reps_n) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	float v[3 + SAT_BINS] = {rep_position(d, r), rep_order(d, r), rep_side(d, r)};
	for (int b = 0;b < SAT_BINS;b++) {
		v[3 + b] = d->reps[r].psi_d[b];
	}
	return float_list(v, 3 + SAT_BINS);
}

// Sample k of the trace as (time ref i-par i-perp psi-par disp), time from the start of the integration and
// psi-par the flux along the current without any correction. nil past the end.
static lbm_value ext_trace(lbm_value *args, lbm_uint argn) {
	data *d = (data*)ARG;

	if (argn != 1 || !VESC_IF->lbm_is_number(args[0])) {
		return VESC_IF->lbm_enc_sym_eerror;
	}

	const int k = VESC_IF->lbm_dec_as_i32(args[0]);
	if (!d->trace || k < 0 || k >= d->trace_n) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	const float *t = d->trace[k];
	const float v[] = {(k * d->trace_step + 1) * d->rd.info.dt, t[0], t[1], t[2], t[3], t[4]};
	return float_list(v, 6);
}

// One angle as (angle target peak ramp drift-par drift-perp duty motion swing), or nil. duty is the largest
// voltage over the most that the drive takes, motion the largest turn of the rotor during the runs at the
// angle, in electrical degrees, by the fitted scale, and swing the largest amplitude of the swing of the rotor
// at the end of their alignments, in electrical degrees.
static lbm_value ext_dir(lbm_value *args, lbm_uint argn) {
	data *d = (data*)ARG;

	if (argn != 1 || !VESC_IF->lbm_is_number(args[0])) {
		return VESC_IF->lbm_enc_sym_eerror;
	}

	const int j = VESC_IF->lbm_dec_as_i32(args[0]);
	if (j < 0 || j >= d->n_dirs) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	const dir_t *a = &d->dir[j];
	const float motion = d->pm > 0.0 ? RAD2DEG_f(fabsf(d->k_motion) * a->disp_max / d->pm) : 0.0;
	const float v[] = {a->angle, a->target, a->peak, a->ramp, a->drift_par, a->drift_perp, a->duty, motion, a->swing};
	return float_list(v, 9);
}

static void stop(void *arg) {
	data *d = (data*)arg;
	d->rd.stop = true;
	VESC_IF->request_terminate(d->thread);
	if (d->dir) {
		VESC_IF->free(d->dir);
	}
	if (d->trace) {
		VESC_IF->free(d->trace);
	}
	if (d->reps) {
		VESC_IF->free(d->reps);
	}
	VESC_IF->free(d);
}

INIT_FUN(lib_info *info) {
	INIT_START

	data *d = VESC_IF->malloc(sizeof(data));
	if (!d) {
		return false;
	}
	*d = (data){0};

	info->stop_fun = stop;
	info->arg = d;

	VESC_IF->lbm_add_extension("ext-sat-start", ext_start);
	VESC_IF->lbm_add_extension("ext-sat-stop", ext_stop);
	VESC_IF->lbm_add_extension("ext-sat-continue", ext_continue);
	VESC_IF->lbm_add_extension("ext-sat-state", ext_state);
	VESC_IF->lbm_add_extension("ext-sat-result", ext_result);
	VESC_IF->lbm_add_extension("ext-sat-info", ext_info);
	VESC_IF->lbm_add_extension("ext-sat-dir", ext_dir);
	VESC_IF->lbm_add_extension("ext-sat-trace", ext_trace);
	VESC_IF->lbm_add_extension("ext-sat-rep", ext_rep);

	d->thread = VESC_IF->spawn(thd, 2048, "Standstill Sat", d);

	return true;
}
