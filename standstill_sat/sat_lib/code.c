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
#include <math.h>

HEADER

#define NUM_BINS			16
#define NUM_CAT				4		// Positive and negative current, each rising and falling
#define NUM_LOBES			4
#define MAX_DIRS			10
#define PRE_SAMPLES			20		// Without current before the triangles, for the drift
#define MAX_RAMP			400
#define MAX_SETTLE			2000
#define BIN_RANGE			1.1		// The bins span the target current times this
#define ALIGN_RAMP_TIME		0.2
#define ALIGN_TURN_RATE		180.0	// Highest degrees per second that the align current turns at
#define ALIGN_APPROACH		30.0	// Degrees that the current turns toward the side of the approach at the end
#define ALIGN_HOLD_TIME		1.0
#define SWING_TIME			0.3		// The last part of the hold, over which the swing of the rotor is measured
#define RAMP_MARGIN			1.5		// Shortest ramp over the one the configured inductance needs at the voltage limit
#define DEG_TO_RAD			(M_PI / 180.0)
#define TRACE_LEN			200		// Samples of the trace of the first run on the q axis, decimated to fit
#define TRACE_CH			5
#define MAX_REPS_LOG		12		// Repeats whose polarity difference on the q axis is kept, see rep_t
#define LOCK_TIME			60.0	// Longest that the align current holds the rotor while it is being locked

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
};

// Sums over the samples of one bin, in the frame of the current: par along it and perp across it. i_perp is
// the current across it, which the current controller does not hold at zero. k is the sample index from the
// start of the integration, for the drift correction afterwards, and disp the displacement of the rotor up to
// a scale, and its square, for the motion correction.
typedef struct {
	float i, i_perp, par, perp, k, disp, disp2;
	int n;
} bin_t;

// One current profile at one angle. The thread sets it up and the PWM callback runs it.
typedef struct {
	float phase_align, phase, i_start, amp, res, bin_scale;
	float cos_phi, sin_phi, psim, dt;
	int n_ramp, n_down, k0, n_total;

	volatile bool active;
	int k;
	float par, perp, vd_last, vq_last, id_last, iq_last, i_peak, duty_max, time;
	float vel, disp, disp_max;
	uint32_t t_start;
	bin_t bins[NUM_CAT][NUM_BINS];
} run_t;

// Totals of the runs at one angle: per polarity and bin the sums of the means of each run, in the frame
// of the current, and of the displacement of the rotor and its square. The angle is from the q axis
// towards negative d.
typedef struct {
	float i[2][NUM_BINS];
	float i_perp[2][NUM_BINS];
	float par[2][NUM_BINS];
	float perp[2][NUM_BINS];
	float disp[2][NUM_BINS];
	float disp2[2][NUM_BINS];
	uint8_t n[2][NUM_BINS];
	float angle, target, amp, peak, ramp, drift_par, drift_perp, duty_max, disp_max, swing;
} dir_t;

/*
 * The difference of the d axis flux on the q axis between the positive and the negative polarity in one repeat
 * for each bin, and of the square of the displacement for its motion correction. By symmetry the flux is the
 * same, so the difference is an error, and over the repeats it shows whether it follows the triangle order, the
 * side of the alignment or the rotor position.
 */
typedef struct {
	float psi_d[NUM_BINS], disp2[NUM_BINS];
} rep_t;

// Sums of the measurement of the swing of the rotor at the end of the alignment, see hold_swing
typedef struct {
	volatile bool on;
	int k, n0, n, m;
	float v0, psi, vq_last, iq_last, t, p, tt, pp, tp;
} swing_t;

typedef struct {
	float current, current_d, i_align, t_ramp, t_settle;
	// The order of the triangles: 1 positive first, -1 negative first and 0 alternating between the repeats,
	// so that the errors that follow the order rather than the current cancel
	float order;
	// The rotor is locked after the first alignment, see wait_lock
	bool locked;
	int n_dirs, repeats, motor, n_settle;
	float res, ind, psim, dt, align_phase, k_motion;
	// The least squares sums of the motion fit, see add_run
	float motion_rw, motion_ww;
	// The resistance from the start arguments, or 0 for the one in the configuration
	float res_arg;

	run_t run;
	swing_t swing;
	// Allocated for the number of angles, as it is the most of the memory
	dir_t *dir;
	int n_alloc;

	// Every trace_step-th sample of the first run on the q axis as (ref i-par i-perp psi-par disp), to see the
	// drift and the motion that the averages hide. Without memory for it there is no trace.
	float (*trace)[TRACE_CH];
	volatile bool trace_on;
	int trace_step, trace_n;

	// The first MAX_REPS_LOG repeats, without memory for them none
	rep_t *reps;
	int reps_n;

	volatile int state;
	volatile int runs;
	lib_thread thread;
} data;

static const float lobe_sign[NUM_LOBES] = {1.0, -1.0, -1.0, 1.0};

// The sine of an angle from 0 to 90 degrees, as sinf from the library brings 4 kB of angle reduction
static float sin_deg(float deg) {
	const float x = deg * DEG_TO_RAD;
	const float x2 = x * x;
	return x * (1.0 - x2 / 6.0 * (1.0 - x2 / 20.0 * (1.0 - x2 / 42.0 * (1.0 - x2 / 72.0 * (1.0 - x2 / 110.0)))));
}

/*
 * Triangles of current: positive, negative, negative and positive, or the other way around with a negative
 * amplitude. Both the integral of the current and
 * its first moment are zero, so the torque leaves the rotor at rest where it started, apart from friction,
 * cogging and the reluctance torque that differs between the polarities. Between the triangles the
 * current is zero for one sample. j counts from the start of the integration.
 */
static float profile(const run_t *r, int j) {
	const int len = 2 * r->n_ramp;
	j -= PRE_SAMPLES;
	if (j < 0 || j >= NUM_LOBES * len) {
		return 0.0;
	}

	const int pos = j % len;
	const float x = pos < r->n_ramp ? pos + 1 : len - 1 - pos;
	return lobe_sign[j / len] * r->amp * x / (float)r->n_ramp;
}

/*
 * The align current is ramped down at the align angle and the current is left to settle at zero at the
 * angle of the run, while the rotor has no time to move. Then the flux linkage v - R * i is integrated
 * every control cycle, along the current and across it, and the samples are sorted into bins of the
 * current, separately for positive and negative current and for rising and falling magnitude. Last the
 * current of the next cycle is set.
 *
 * The torque turns the rotor, and the magnet flux then adds psi_m * sin(angle) on the q axis of the rotor
 * and psi_m * (cos(angle) - 1) on the d axis. The displacement is the double integral of the torque over
 * the inertia, which is not known, so the torque without its constant factors, from the current and the
 * flux so far, is integrated twice here, and the scale is fitted afterwards.
 */
/*
 * One sample of the swing measurement: the mean of the voltage across the current, less the resistance,
 * over the first n0 samples, and then the flux of that voltage without its mean, with a line fitted through
 * it over n samples, the time centered.
 */
static void swing_sample(data *d, float iq) {
	swing_t *s = &d->swing;
	if (s->k > 0) {
		const float v = s->vq_last - d->res * 0.5 * (iq + s->iq_last);
		if (s->k <= s->n0) {
			s->v0 += v / (float)s->n0;
		} else {
			s->psi += v - s->v0;
			const float t = (float)(s->k - s->n0) - 0.5 * (float)s->n;
			s->t += t;
			s->p += s->psi;
			s->tt += t * t;
			s->pp += s->psi * s->psi;
			s->tp += t * s->psi;
			s->m++;
		}
	}
	s->vq_last = VESC_IF->foc_get_vq_raw();
	s->iq_last = iq;
	if (++s->k > s->n0 + s->n) {
		s->on = false;
	}
}

static void bin_add(bin_t *bin, float i, float i_perp, float par, float perp, float k, float disp) {
	bin->i += i;
	bin->i_perp += i_perp;
	bin->par += par;
	bin->perp += perp;
	bin->k += k;
	bin->disp += disp;
	bin->disp2 += disp * disp;
	bin->n++;
}

static void pwm_cb(void) {
	data *d = (data*)ARG;
	run_t *r = &d->run;
	if (!r->active && !d->swing.on) {
		return;
	}

	// With two motors this runs in the interrupts of both
	const int isr_motor = VESC_IF->mc_isr_motor();
	if (isr_motor != 0 && isr_motor != d->motor) {
		return;
	}

	// The frame of the open loop phase has its d axis along the current
	const float id = VESC_IF->foc_get_id_raw();
	const float iq = VESC_IF->foc_get_iq_raw();

	if (!r->active) {
		swing_sample(d, iq);
		return;
	}
	const float i_abs = fabsf(id);
	const int j = r->k - r->k0;

	if (j == 0) {
		r->t_start = VESC_IF->timer_time_now();
	} else if (j > 0) {
		// The voltage set in the last cycle was applied until this sample, as the observer also assumes.
		// In volt-samples, scaled to Wb afterwards with the measured cycle time.
		const float d_par = r->vd_last - r->res * 0.5 * (id + r->id_last);
		const float d_perp = r->vq_last - r->res * 0.5 * (iq + r->iq_last);
		r->par += d_par;
		r->perp += d_perp;

		// The rotor moves by the torque of the last sample, in the frame of the rotor
		const float lam_d = (r->par * r->cos_phi - r->perp * r->sin_phi) * r->dt;
		const float lam_q = (r->par * r->sin_phi + r->perp * r->cos_phi) * r->dt;
		const float id_r = r->id_last * r->cos_phi - r->iq_last * r->sin_phi;
		const float iq_r = r->id_last * r->sin_phi + r->iq_last * r->cos_phi;
		r->vel += (r->psim + lam_d) * iq_r - lam_q * id_r;
		r->disp += r->vel;
		r->disp_max = fmaxf(r->disp_max, fabsf(r->disp));

		const float i_abs_last = fabsf(r->id_last);
		const int b = (int)(i_abs * r->bin_scale);
		const int c = (id < 0.0 ? 2 : 0) + (i_abs < i_abs_last ? 1 : 0);
		if (b < NUM_BINS) {
			bin_add(&r->bins[c][b], id, iq, r->par, r->perp, j, r->disp);
		}

		// A fast ramp steps over bins in one cycle, which would leave them without this run, and the fit of
		// the inductance at zero current followed the noise of the bins with few runs. They get the sample
		// interpolated to their middle current between the last sample and this one, of the same polarity.
		const int b_last = (int)(i_abs_last * r->bin_scale);
		const int lo = (b < b_last ? b : b_last) + 1;
		const int hi = (b > b_last ? b : b_last) - 1;
		if ((id < 0.0) == (r->id_last < 0.0) && lo <= hi) {
			const float step_inv = 1.0 / (i_abs - i_abs_last);
			for (int m = lo;m <= hi && m < NUM_BINS;m++) {
				// The part of the step that is still to come after the middle of the bin
				const float g = (i_abs - ((float)m + 0.5) / r->bin_scale) * step_inv;
				bin_add(&r->bins[c][m], id - g * (id - r->id_last), iq - g * (iq - r->iq_last), r->par - g * d_par,
						r->perp - g * d_perp, (float)j - g, r->disp - g * r->vel);
			}
		}

		if (d->trace_on && (j - 1) % d->trace_step == 0 && d->trace_n < TRACE_LEN) {
			float *t = d->trace[d->trace_n++];
			t[0] = profile(r, j);
			t[1] = id;
			t[2] = iq;
			t[3] = r->par * r->dt;
			t[4] = r->disp;
		}

		r->i_peak = fmaxf(r->i_peak, i_abs);
		r->duty_max = fmaxf(r->duty_max, fabsf(VESC_IF->mc_get_duty_cycle_now()));
	}

	// The voltage of the next cycle, without the filter that foc_get_vd has at low speed, which would make
	// the flux lag the current. From firmware 8.00 it is also without the dead time compensation, which
	// takes the sign of the lagging filtered current and kept it at zero current, so that in a simulation it
	// put the inductance at zero current up to 87 % high. The dead time itself is odd in the current and
	// cancels between the triangles.
	r->vd_last = VESC_IF->foc_get_vd_raw();
	r->vq_last = VESC_IF->foc_get_vq_raw();
	r->id_last = id;
	r->iq_last = iq;

	r->k++;
	if (r->k >= r->n_total) {
		r->time = VESC_IF->timer_seconds_elapsed_since(r->t_start);
		VESC_IF->foc_update_openloop_phase(0.0, r->phase);
		r->active = false;
		return;
	}

	if (r->k < r->n_down) {
		VESC_IF->foc_update_openloop_phase(r->i_start * (float)(r->n_down - 1 - r->k) / (float)r->n_down, r->phase_align);
	} else {
		VESC_IF->foc_update_openloop_phase(profile(r, r->k - r->k0), r->phase);
	}
}

static bool aborted(data *d) {
	if (VESC_IF->should_terminate() || d->state == STATE_STOPPED) {
		d->state = STATE_STOPPED;
		return true;
	}

	if (VESC_IF->mc_get_fault() != FAULT_CODE_NONE) {
		d->state = STATE_FAULT;
		return true;
	}

	return false;
}

/*
 * Ramps the open loop current from i_start to i_end and its phase from ph_start to ph_end over the time. The
 * rotor follows the current like a mass on a spring, with hardly any damping, as the current controller
 * cancels the voltage that its motion induces. A step in the current or in the speed of the phase sets it
 * swinging, so both start and stop smoothly and change in small steps, with the highest speed 1.5 times the
 * mean.
 */
static bool hold(data *d, float time, float i_start, float i_end, float ph_start, float ph_end) {
	const uint32_t start = VESC_IF->timer_time_now();
	for (float t = 0.0;t < time;t = VESC_IF->timer_seconds_elapsed_since(start)) {
		if (aborted(d)) {
			return false;
		}
		// Commands from libraries do not reset the timeout
		VESC_IF->timeout_reset();
		const float f = t / time;
		const float g = f * f * (3.0 - 2.0 * f);
		VESC_IF->foc_set_openloop_phase(i_start + (i_end - i_start) * g, ph_start + (ph_end - ph_start) * g);
		VESC_IF->sleep_ms(1);
	}
	return true;
}

// An angle in degrees within -180 to 180, without fmodf from the library. The angles here are at most a turn
// or two off.
static float wrap_deg(float a) {
	while (a >= 180.0) {
		a -= 360.0;
	}
	while (a < -180.0) {
		a += 360.0;
	}
	return a;
}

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

/*
 * Holds the align current for SWING_TIME and measures how much the rotor still swings, as the amplitude in
 * electrical degrees. Turning by an angle changes the magnet flux across the current by psi_m times the
 * angle, so the PWM callback integrates the voltage across it, see swing_sample. Its offset, the mean over
 * the first third, is taken out, and a line is fitted through the flux over the rest, as that mean is off by
 * the part of a swing that it covers. What remains is taken as a sine. 0 without the flux linkage.
 */
static bool hold_swing(data *d, float phase, float *amp) {
	swing_t *s = &d->swing;
	*s = (swing_t){0};
	s->n0 = (int)(SWING_TIME / (3.0 * d->dt));
	s->n = 2 * s->n0;
	__asm__ volatile("" ::: "memory");
	s->on = true;
	const bool ok = hold(d, SWING_TIME, d->i_align, d->i_align, phase, phase);
	// The callback may lag the timer by a few samples
	for (int k = 0;ok && s->on && k < 20;k++) {
		VESC_IF->sleep_ms(1);
	}
	s->on = false;
	VESC_IF->sleep_ms(1);

	*amp = 0.0;
	if (s->m > 10 && d->psim > 0.0) {
		const float m = (float)s->m;
		const float mt = s->t / m, mp = s->p / m;
		const float vt = s->tt / m - mt * mt;
		const float cov = s->tp / m - mt * mp;
		const float res = s->pp / m - mp * mp - (vt > 0.0 ? cov * cov / vt : 0.0);
		*amp = sqrtf(2.0 * fmaxf(res, 0.0)) * d->dt / d->psim * (180.0 / M_PI);
	}
	return ok;
}

// Turns the align current from at to the phase the short way, and leaves at there
static bool turn(data *d, float *at, float phase) {
	const float delta = wrap_deg(phase - *at);
	const float from = *at;
	*at = from + delta;
	return hold(d, 1.5 * fabsf(delta) / ALIGN_TURN_RATE, d->i_align, d->i_align, from, *at);
}

/*
 * Turns the d axis of the rotor to the phase with current and holds it there. Friction holds the rotor
 * behind the current, by the same angle each time it comes from the same side, which averaging the repeats
 * would not remove. So the current comes to the phase turning toward side, 1 or -1, over the last
 * ALIGN_APPROACH degrees at least, and the repeats alternate the side. Then the rotor is behind by as much
 * either way, which cancels with an even number of repeats and leaves one part in their number with an
 * odd number.
 *
 * The current comes up at the phase of the last alignment, where the rotor is, and turns on to the start
 * of the approach unless the turn to the phase ends toward the side already. When the rotor is near the
 * start of the approach the current comes up there. The current is ramped, as a step makes the rotor
 * swing. The run ramps the current down only right before its triangles, so that cogging has no time to
 * turn the rotor away. swing is the swing of the rotor that is left at the end, see hold_swing. A locked
 * rotor has no friction to approach from a side, and with side 0 the current comes straight to the phase.
 */
static bool align(data *d, float phase, float side, float *swing) {
	const float start = phase - side * ALIGN_APPROACH;
	float at = d->align_phase;
	const bool direct = wrap_deg(phase - at) * side >= ALIGN_APPROACH;
	if (!direct && fabsf(wrap_deg(start - at)) <= ALIGN_APPROACH) {
		at = start;
	}
	d->align_phase = phase;

	return hold(d, ALIGN_RAMP_TIME, 0.0, d->i_align, at, at) &&
			(direct || turn(d, &at, start)) &&
			turn(d, &at, phase) &&
			hold(d, ALIGN_HOLD_TIME - SWING_TIME, d->i_align, d->i_align, phase, phase) &&
			hold_swing(d, phase, swing);
}

/*
 * Aligns the rotor at phase 0 while it is still free, and holds it there with the align current until the UI
 * continues, so that the rotor can be locked where every run assumes its d axis. The alignments of the runs
 * can not turn it after that.
 */
static bool wait_lock(data *d) {
	float swing;
	if (!align(d, 0.0, 1.0, &swing)) {
		return false;
	}

	d->state = STATE_LOCK;
	const uint32_t start = VESC_IF->timer_time_now();
	while (d->state == STATE_LOCK) {
		if (VESC_IF->timer_seconds_elapsed_since(start) > LOCK_TIME) {
			d->state = STATE_LOCK_TIMEOUT;
			return false;
		}
		if (!hold(d, 0.1, d->i_align, d->i_align, 0.0, 0.0)) {
			return false;
		}
	}
	return true;
}

static bool run_profile(data *d, float phase_align, float phase, float amp, int n_ramp, float i_range, float i_start,
		bool trace) {
	run_t *r = &d->run;
	r->active = false;

	for (int c = 0;c < NUM_CAT;c++) {
		for (int b = 0;b < NUM_BINS;b++) {
			r->bins[c][b] = (bin_t){0};
		}
	}

	r->phase_align = phase_align;
	r->phase = phase;
	r->i_start = i_start;
	r->amp = amp;
	r->res = d->res;
	r->bin_scale = NUM_BINS / (BIN_RANGE * i_range);
	r->n_ramp = n_ramp;
	// The frame of the current is turned from the d axis of the rotor by the phase of the run from the
	// alignment, 90 degrees and more
	const float angle = phase - phase_align - 90.0;
	r->cos_phi = -sin_deg(angle);
	r->sin_phi = sin_deg(90.0 - angle);
	r->psim = d->psim;
	r->dt = d->dt;
	// The align current is ramped down as fast as the triangles ramp
	r->n_down = i_start > 0.0 ? n_ramp : 0;
	r->k0 = r->n_down + d->n_settle;
	r->n_total = r->k0 + PRE_SAMPLES + NUM_LOBES * 2 * n_ramp + d->n_settle;
	r->k = 0;
	r->par = 0.0;
	r->perp = 0.0;
	r->vd_last = 0.0;
	r->vq_last = 0.0;
	r->id_last = 0.0;
	r->iq_last = 0.0;
	r->i_peak = 0.0;
	r->duty_max = 0.0;
	r->time = 0.0;
	r->vel = 0.0;
	r->disp = 0.0;
	r->disp_max = 0.0;
	d->trace_on = trace && d->trace;
	if (d->trace_on) {
		d->trace_step = (r->n_total - 1 - r->k0 + TRACE_LEN - 1) / TRACE_LEN;
		d->trace_n = 0;
	}

	// Before the cycle time is known it is assumed to be at most 200 us
	const float timeout = 2.0 * r->n_total * (d->dt > 0.0 ? d->dt : 200e-6) + 0.1;

	// The update from the PWM callback only works in open loop phase mode, so the off delay keeps the motor
	// in that mode while the current is zero. Set here, as the alignments with a long turn to the next rotor
	// position outlast a delay set before them.
	VESC_IF->mc_set_current_off_delay(timeout);

	// The setup must be written before the interrupt sees active
	__asm__ volatile("" ::: "memory");
	r->active = true;

	const uint32_t start = VESC_IF->timer_time_now();
	while (r->active) {
		VESC_IF->timeout_reset();
		if (aborted(d)) {
			r->active = false;
			return false;
		}
		if (VESC_IF->timer_seconds_elapsed_since(start) > timeout) {
			r->active = false;
			d->state = STATE_TIMEOUT;
			return false;
		}
		VESC_IF->sleep_ms(1);
	}

	return true;
}

/*
 * Samples per ramp for the requested time, or longer when the configured inductance needs more at the
 * voltage limit, with margin as Lq is above it. -1 when the resistance takes all of the voltage.
 */
static int ramp_samples(data *d, float amp) {
	const float v_max = VESC_IF->get_cfg_float(CFG_PARAM_l_max_duty) *
			VESC_IF->mc_get_input_voltage_filtered() * (1.0 / sqrtf(3.0));
	const float v_left = v_max - d->res * amp;
	if (v_left <= 0.0) {
		return -1;
	}

	const float t = fmaxf(d->t_ramp, RAMP_MARGIN * d->ind * amp / v_left);
	int n = (int)(t / d->dt + 0.5);
	if (n < 4) {
		n = 4;
	} else if (n > MAX_RAMP) {
		n = MAX_RAMP;
	}
	return n;
}

/*
 * Adds the bins of the run to the totals of its angle. The flux of each sample is corrected by a line
 * from zero at the start to the value at the end, where the current is back at zero. That removes
 * constant offsets, such as from the current measurement. The errors that are odd in the current, from
 * the resistance and the dead time, cancel between the two triangles of each polarity instead, and the
 * timing of the voltage between rising and falling current, so those means get equal weight.
 */
static void add_run(data *d, dir_t *a, int rep) {
	run_t *r = &d->run;
	const int n_int = r->n_total - 1 - r->k0;
	const float dt = r->time / (float)n_int;
	const float drift_par = r->par / (float)n_int;
	const float drift_perp = r->perp / (float)n_int;
	// The drift correction also takes a line of the motion error, from zero to its value at the end
	const float drift_disp = r->disp / (float)n_int;
	const float drift_disp2 = r->disp * r->disp / (float)n_int;

	rep_t *entry = a->angle == 0.0 && d->reps && rep < MAX_REPS_LOG ? &d->reps[rep] : 0;

	for (int b = 0;b < NUM_BINS;b++) {
		float i_m[2], par_m[2], perp_m[2], disp_m[2], disp2_m[2];
		bool ok[2];
		for (int pol = 0;pol < 2;pol++) {
			const bin_t *rise = &r->bins[2 * pol][b];
			const bin_t *fall = &r->bins[2 * pol + 1][b];
			ok[pol] = rise->n > 0 && fall->n > 0;
			if (!ok[pol]) {
				continue;
			}
			i_m[pol] = 0.5 * (rise->i / rise->n + fall->i / fall->n);
			par_m[pol] = 0.5 * dt * ((rise->par - drift_par * rise->k) / rise->n +
					(fall->par - drift_par * fall->k) / fall->n);
			perp_m[pol] = 0.5 * dt * ((rise->perp - drift_perp * rise->k) / rise->n +
					(fall->perp - drift_perp * fall->k) / fall->n);
			disp_m[pol] = 0.5 * ((rise->disp - drift_disp * rise->k) / rise->n +
					(fall->disp - drift_disp * fall->k) / fall->n);
			disp2_m[pol] = 0.5 * ((rise->disp2 - drift_disp2 * rise->k) / rise->n +
					(fall->disp2 - drift_disp2 * fall->k) / fall->n);
			a->i[pol][b] += i_m[pol];
			a->i_perp[pol][b] += 0.5 * (rise->i_perp / rise->n + fall->i_perp / fall->n);
			a->par[pol][b] += par_m[pol];
			a->perp[pol][b] += perp_m[pol];
			a->disp[pol][b] += disp_m[pol];
			a->disp2[pol][b] += disp2_m[pol];
			a->n[pol][b]++;
		}

		// On the q axis the d axis flux is the flux across the current with the sign turned
		if (entry) {
			entry->psi_d[b] = ok[0] && ok[1] ? perp_m[1] - perp_m[0] : NAN;
			entry->disp2[b] = ok[0] && ok[1] ? disp2_m[0] - disp2_m[1] : 0.0;
		}

		/*
		 * The scale of the displacement to the error of the q axis flux, psi_m * angle, by least squares over
		 * the bins of each run, as the motion turns around with the order of the triangles. On the q axis the
		 * flux is odd in the current, so whatever the polarities differ by is error. The resistance, the dead
		 * time and the timing cancel within each polarity, which leaves the motion, as the rotor turns
		 * furthest during the middle two triangles. The flux of the negative polarity is scaled to the current
		 * of the positive one in the same bin, and on the q axis the q axis of the rotor is along the current.
		 */
		if (a->angle == 0.0 && ok[0] && ok[1] && i_m[1] < 0.0) {
			const float scale = -i_m[0] / i_m[1];
			const float e = par_m[0] + scale * par_m[1];
			const float w = disp_m[0] + scale * disp_m[1];
			d->motion_rw += e * w;
			d->motion_ww += w * w;
		}
	}

	if (entry) {
		d->reps_n = rep + 1;
	}

	a->peak = r->i_peak;
	a->drift_par = fmaxf(a->drift_par, fabsf(r->par * dt));
	a->drift_perp = fmaxf(a->drift_perp, fabsf(r->perp * dt));
	a->duty_max = fmaxf(a->duty_max, r->duty_max);
	a->disp_max = fmaxf(a->disp_max, r->disp_max);
	d->dt = dt;
}

// Each repeat comes to the alignment from the other side, see align, and with the order alternating the order
// changes with the side, so that an even number of repeats cancels both. A locked rotor stays at the position
// of the first alignment.
static float rep_order(const data *d, int rep) {
	return d->order != 0.0 ? d->order : ((rep & 1) ? -1.0 : 1.0);
}
static float rep_side(const data *d, int rep) {
	return d->locked ? 0.0 : ((rep & 1) ? -1.0 : 1.0);
}
static float rep_position(const data *d, int rep) {
	return d->locked ? 0.0 : position(rep, d->repeats);
}

static void measure(data *d) {
	VESC_IF->mc_select_motor_thread(d->motor);

	d->res = d->res_arg > 0.0 ? d->res_arg : VESC_IF->get_cfg_float(CFG_PARAM_foc_motor_r);
	d->ind = VESC_IF->get_cfg_float(CFG_PARAM_foc_motor_l);
	d->psim = VESC_IF->get_cfg_float(CFG_PARAM_foc_motor_flux_linkage);
	d->k_motion = 0.0;
	d->motion_rw = 0.0;
	d->motion_ww = 0.0;
	d->reps_n = 0;
	const float i_lim = VESC_IF->get_cfg_float(CFG_PARAM_l_current_max);
	const float i_max = fminf(d->current, i_lim);
	const float i_d_max = fminf(d->current_d, i_lim);

	// Angles evenly from the q axis to the negative d axis. The current is at most i_max, and its d
	// component at most i_d_max.
	for (int j = 0;j < d->n_dirs;j++) {
		dir_t *a = &d->dir[j];
		*a = (dir_t){0};
		a->angle = d->n_dirs > 1 ? 90.0 * (float)j / (float)(d->n_dirs - 1) : 0.0;
		const float s = sin_deg(a->angle);
		a->target = s * i_max > i_d_max ? i_d_max / s : i_max;
		a->amp = a->target;
	}

	d->runs = 0;
	d->dt = 0.0;
	d->align_phase = 0.0;
	d->n_settle = PRE_SAMPLES;
	VESC_IF->mc_set_pwm_callback(pwm_cb);

	// The cycle time, from a run without current
	d->trace_n = 0;
	if (!run_profile(d, 0.0, 0.0, 0.0, 10, 1.0, 0.0, false)) {
		return;
	}
	d->dt = d->run.time / (float)(d->run.n_total - 1 - d->run.k0);

	// The time for the current to settle at zero, which the lag of the current controller sets
	const int n_settle = (int)(d->t_settle / d->dt) + PRE_SAMPLES;
	d->n_settle = n_settle > MAX_SETTLE ? MAX_SETTLE : n_settle;

	if (d->locked && !wait_lock(d)) {
		return;
	}

	for (int rep = 0;rep < d->repeats;rep++) {
		// Each repeat at another rotor position, which averages the slotting, cogging and the phases, see
		// position, and approached from the other side, which cancels the friction, see align
		const float phase_align = rep_position(d, rep);
		const float side = rep_side(d, rep);
		const float order = rep_order(d, rep);

		for (int j = 0;j < d->n_dirs;j++) {
			dir_t *a = &d->dir[j];
			if (a->target <= 0.0) {
				continue;
			}

			const int n = ramp_samples(d, fmaxf(a->amp, d->i_align));
			if (n < 0) {
				d->state = STATE_NO_VOLTAGE;
				return;
			}
			a->ramp = n * d->dt;

			// From the aligned d axis 90 degrees is the q axis and 180 degrees negative d
			float swing = 0.0;
			if (!align(d, phase_align, side, &swing) ||
					!run_profile(d, phase_align, phase_align + 90.0 + a->angle, order * a->amp, n, a->target, d->i_align,
							rep == 0 && a->angle == 0.0)) {
				return;
			}
			add_run(d, a, rep);
			a->swing = fmaxf(a->swing, swing);

			// The current lags the reference, so the next run scales the reference for the peak to reach the target
			if (a->peak > 0.1 * a->target) {
				a->amp *= a->target / a->peak;
				a->amp = fminf(fmaxf(a->amp, 0.5 * a->target), i_lim);
			}

			d->runs++;
		}
	}

	if (d->state == STATE_RUNNING) {
		// On a locked rotor the polarities differ only by other errors, which the fit would take as motion
		d->k_motion = d->motion_ww > 0.0 && !d->locked ? d->motion_rw / d->motion_ww : 0.0;
		d->state = STATE_DONE;
	}
}

static void thd(void *arg) {
	data *d = (data*)arg;

	while (!VESC_IF->should_terminate()) {
		if (d->state == STATE_START) {
			d->state = STATE_RUNNING;
			measure(d);
			d->run.active = false;
			VESC_IF->mc_set_pwm_callback(0);
			VESC_IF->mc_release_motor();
		}
		VESC_IF->sleep_ms(10);
	}
}

static lbm_value ext_start(lbm_value *args, lbm_uint argn) {
	data *d = (data*)ARG;

	if (argn < 2 || argn > 10) {
		VESC_IF->lbm_set_error_reason("Format: (ext-sat-start current current-d optAngles optRampMs optAlignCurrent optRepeats optSettleMs optRes optOrder optLocked)");
		return VESC_IF->lbm_enc_sym_eerror;
	}

	for (lbm_uint i = 0;i < argn;i++) {
		if (!VESC_IF->lbm_is_number(args[i])) {
			return VESC_IF->lbm_enc_sym_terror;
		}
	}

	if (d->state == STATE_START || d->state == STATE_RUNNING || d->state == STATE_LOCK) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	// The hooks came with firmware 8.00. Older firmware leaves the pointers at 0.
	if (!VESC_IF->foc_get_id_raw || !VESC_IF->foc_get_iq_raw || !VESC_IF->foc_update_openloop_phase ||
			!VESC_IF->mc_isr_motor || !VESC_IF->foc_get_vd_raw || !VESC_IF->foc_get_vq_raw) {
		d->state = STATE_NO_FIRMWARE;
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

	d->t_ramp = (argn > 3 ? VESC_IF->lbm_dec_as_float(args[3]) : 1.0) * 1e-3;
	d->i_align = fmaxf(argn > 4 ? VESC_IF->lbm_dec_as_float(args[4]) : 0.25 * fmaxf(d->current, d->current_d), 0.0);

	int repeats = argn > 5 ? VESC_IF->lbm_dec_as_i32(args[5]) : 5;
	d->repeats = repeats < 1 ? 1 : (repeats > 100 ? 100 : repeats);

	d->t_settle = fmaxf(argn > 6 ? VESC_IF->lbm_dec_as_float(args[6]) : 2.0, 0.0) * 1e-3;
	d->res_arg = argn > 7 ? VESC_IF->lbm_dec_as_float(args[7]) : 0.0;
	const int order = argn > 8 ? VESC_IF->lbm_dec_as_i32(args[8]) : 0;
	d->order = order > 0 ? 1.0 : (order < 0 ? -1.0 : 0.0);
	d->locked = argn > 9 && VESC_IF->lbm_dec_as_i32(args[9]) != 0;

	const int motor = VESC_IF->mc_get_motor_thread();
	d->motor = motor > 0 ? motor : 1;
	d->state = STATE_START;

	return VESC_IF->lbm_enc_sym_true;
}

static lbm_value ext_stop(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	if (d->state == STATE_START || d->state == STATE_RUNNING || d->state == STATE_LOCK) {
		d->state = STATE_STOPPED;
	}
	return VESC_IF->lbm_enc_sym_true;
}

static lbm_value ext_continue(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	if (d->state == STATE_LOCK) {
		d->state = STATE_RUNNING;
	}
	return VESC_IF->lbm_enc_sym_true;
}

static lbm_value ext_state(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	return VESC_IF->lbm_cons(VESC_IF->lbm_enc_i(d->state), VESC_IF->lbm_enc_i(d->runs));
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
	if (j < 0 || j >= d->n_dirs || pol < 0 || pol > 1 || b < 0 || b >= NUM_BINS) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	const dir_t *a = &d->dir[j];
	const int n = a->n[pol][b];
	if (n == 0) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	// The frame of the current is turned from the d axis of the rotor by 90 degrees and the angle
	const float c = -sin_deg(a->angle);
	const float s = sin_deg(90.0 - a->angle);
	const float i = a->i[pol][b] / n;
	const float par = a->par[pol][b] / n;
	const float perp = a->perp[pol][b] / n;
	const float i_perp = a->i_perp[pol][b] / n;

	// The motion error is psi_m * angle on the q axis and -psi_m * angle^2 / 2 on the d axis
	const float k = d->k_motion;
	const float raw_q = par * s + perp * c;
	const float raw_d = par * c - perp * s;
	const float psi_q = raw_q - k * a->disp[pol][b] / n;
	float psi_d = raw_d;
	if (d->psim > 0.0) {
		psi_d += 0.5 * k * k / d->psim * a->disp2[pol][b] / n;
	}

	const float v[] = {i * c - i_perp * s, i * s + i_perp * c, psi_d, psi_q, n, raw_d, raw_q};
	return float_list(v, 7);
}

// (dt settle-time angles k-motion trace-length order repeats-logged locked). k-motion is signed: rotor motion toward the current
// gives it above zero, so below zero the polarities differ by something else.
static lbm_value ext_info(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	const float v[] = {d->dt, d->n_settle * d->dt, d->n_dirs, d->k_motion, d->trace_n, d->order, d->reps_n, d->locked};
	return float_list(v, 8);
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

	const rep_t *e = &d->reps[r];
	const float scale = d->psim > 0.0 ? 0.5 * d->k_motion * d->k_motion / d->psim : 0.0;
	float v[3 + NUM_BINS] = {rep_position(d, r), rep_order(d, r), rep_side(d, r)};
	for (int b = 0;b < NUM_BINS;b++) {
		v[3 + b] = e->psi_d[b] + scale * e->disp2[b];
	}
	return float_list(v, 3 + NUM_BINS);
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
	const float v[] = {(k * d->trace_step + 1) * d->dt, t[0], t[1], t[2], t[3], t[4]};
	return float_list(v, 6);
}

// One angle as (angle target peak ramp drift-par drift-perp duty motion swing), or nil. motion is the largest
// turn of the rotor during the runs at the angle, in electrical degrees, by the fitted scale, and swing the
// largest amplitude of the swing of the rotor at the end of their alignments, in electrical degrees.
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
	const float motion = d->psim > 0.0 ? fabsf(d->k_motion) * a->disp_max / d->psim * (180.0 / M_PI) : 0.0;
	const float v[] = {a->angle, a->target, a->peak, a->ramp, a->drift_par, a->drift_perp, a->duty_max, motion, a->swing};
	return float_list(v, 9);
}

static void stop(void *arg) {
	data *d = (data*)arg;
	d->run.active = false;
	VESC_IF->mc_set_pwm_callback(0);
	VESC_IF->request_terminate(d->thread);
	if (d->state == STATE_RUNNING || d->state == STATE_LOCK) {
		VESC_IF->mc_release_motor();
	}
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
