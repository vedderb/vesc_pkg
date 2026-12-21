// SPDX-License-Identifier: GPL-3.0-or-later
// Triangles of current along rays from the q axis toward negative d, as
// Standstill Saturation measures its flux map, with ramps as fast as the
// voltage allows, as the rotor turns by the square of their time.
#include "sat_model.h"
#include "utils_math.h"
#include <math.h>

enum { UP, TURN, TURN2, HOLD, DOWN, SETTLE, RUN };

// Samples without current before and after the triangles, for the drift
#define QUIET 8
// The align current comes to the position over at least this, see sat_setup_t
#define APPROACH (30.f * (float)M_PI / 180.f)
// Most speed of the align current as it turns, at the middle of a turn, which
// the rotor follows without swinging
#define TURN_RATE ((float)M_PI)

// The q current of the lobes. Its integral and its first moment are zero, and
// the torque turns around with it, as psi_d is even in iq and psi_q odd, so the
// rotor ends near where it started. With the d current turned around as well
// the reluctance torque would not, and would turn the rotor by 10 degrees on
// the ray at 45 degrees.
static const float lobe_sign[4] = {1.f, -1.f, -1.f, 1.f};

static float wrap(float a) {
	while (a > (float)M_PI) {
		a -= 2.f * (float)M_PI;
	}
	while (a < -(float)M_PI) {
		a += 2.f * (float)M_PI;
	}
	return a;
}

static int turn_samples(float a, float dt) {
	return (int)(1.5f * fabsf(a) / (TURN_RATE * dt));
}

// From the frame of the stator to that of the aligned rotor, and back
static void to_rotor(const sat_run_t *r, float *x, float *y) {
	float a = *x;
	*x = r->pc * a + r->ps * *y;
	*y = r->pc * *y - r->ps * a;
}

static void to_stator(const sat_run_t *r, float *x, float *y) {
	float a = *x;
	*x = r->pc * a - r->ps * *y;
	*y = r->ps * a + r->pc * *y;
}

__attribute__((cold)) bool sat_begin(sat_run_t *r, const sat_setup_t *s) {
	float dt = s->dt, voltage = s->voltage, ld = s->ld, lq = s->lq, pm = s->pm, resistance = s->r;
	if (!(dt > 0.f && s->peak > 0.f && voltage > 0.f && ld > 0.f && lq > 0.f && pm > 0.f && resistance > 0.f &&
			s->bins > 0 && s->bins <= SAT_BINS)) {
		return false;
	}
	*r = (sat_run_t){.dt = dt, .r = resistance, .ld = ld, .lq = lq, .pm = pm, .voltage = voltage, .dead = s->dead,
			.gain = 1.f, .ud = s->ud, .uq = s->uq, .kp = .15f * ld / dt, .ki = .15f * resistance, .peak = s->peak,
			.order = s->order, .opposite = s->opposite, .n_bins = s->bins, .trace = s->trace,
			.trace_len = s->trace_len};
	// As the flux calibration aligns, see foc_flux_begin
	r->align = fminf(s->align, .5f * voltage / resistance);
	if (lq > ld) {
		r->align = fminf(r->align, .39f * pm / (lq - ld));
	}
	// The ramp at Ld and Lq of the configuration leaves a tenth of the voltage
	// to correct the current, as the command follows the inductance that it
	// measures. A free rotor turns by the square of the ramp time.
	float l = sqrtf(SQ(ld * r->ud) + SQ(lq * r->uq));
	float left = .9f * voltage - resistance * r->peak;
	if (!(left > .2f * voltage)) {
		return false;
	}
	r->n_ramp = (int)(l * r->peak / (left * dt)) + 1;
	// The current runs ahead of the reference by most of a step before the
	// command has measured the inductance, and must stay below the drive
	// limit. A light QS138 passed it at 5.
	if (r->n_ramp < s->min_ramp) {
		r->n_ramp = s->min_ramp;
	}
	r->step = r->peak / r->n_ramp;
	int ms = (int)(.001f / dt + .5f);
	r->n_up = 250 * ms;
	r->n_hold = (int)(s->hold * 1e3f + .5f) * ms;
	r->ps = sinf(s->position);
	r->pc = cosf(s->position);
	// The path of the align current in the frame of the position, where it
	// ends at 0
	r->from = wrap(s->from - s->position);
	r->via = wrap(s->via - s->position);
	float start = -s->side * APPROACH;
	bool direct = -r->via * s->side >= APPROACH;
	// A rotor near the start of the approach is turned there as the current comes up
	if (!direct && fabsf(wrap(start - r->via)) <= APPROACH) {
		r->via = start;
	}
	r->turn[0] = r->via;
	r->turn[1] = direct ? r->via : r->via + wrap(start - r->via);
	r->turn[2] = r->turn[1] + wrap(-r->turn[1]);
	r->n_turn[0] = turn_samples(r->turn[1] - r->turn[0], dt);
	r->n_turn[1] = turn_samples(r->turn[2] - r->turn[1], dt);
	r->swing.n0 = (int)(s->swing / (3.f * dt));
	r->swing.n = 2 * r->swing.n0;
	if (r->trace) {
		r->trace_step = (2 * QUIET + 8 * r->n_ramp + r->trace_len) / r->trace_len;
	}
	return r->align > .025f * r->peak;
}

int sat_samples(const sat_run_t *r) {
	return r->n_up + r->n_turn[0] + r->n_turn[1] + r->n_hold + r->n_ramp + SAT_SETTLE + 2 * QUIET + 8 * r->n_ramp + 1;
}

static float soft_sign(float x) {
	return x > 1.f ? 1.f : x < -1.f ? -1.f : x;
}

// The voltage that the dead time takes from the bridge at the current a, b
// of the stator, as the firmware compensates it. The signs of the phase
// currents turn over one step of the ramps, as the ripple turns them near
// zero. On a motor of 10 uH it is more than the ramps need, and its integral
// over a lobe more than the flux.
static void dead_volts(const sat_run_t *r, float a, float b, float *x, float *y) {
	float w = 1.f / r->step;
	float sa = soft_sign(a * w), sb = soft_sign((-.5f * a + SQRT3_BY_2 * b) * w);
	float sc = soft_sign((-.5f * a - SQRT3_BY_2 * b) * w);
	*x = r->dead * (1.f / 3.f) * (2.f * sa - sb - sc);
	*y = r->dead * ONE_BY_SQRT3 * (sb - sc);
}

// The voltage of the stator that moves the current of the rotor by dd and dq
// in one sample, with the dead time at the current a, b of the rotor
static void volts(const sat_run_t *r, float ia, float ib, float dd, float dq, float a, float b,
		float *alpha, float *beta) {
	float x, y;
	*alpha = r->r * ia + r->ld * dd / r->dt;
	*beta = r->r * ib + r->lq * dq / r->dt;
	to_stator(r, alpha, beta);
	to_stator(r, &a, &b);
	dead_volts(r, a, b, &x, &y);
	*alpha += x;
	*beta += y;
	utils_saturate_vector_2d_call(alpha, beta, r->voltage);
}

static void bin_add(sat_bin_t *b, float id, float iq, float psi_d, float psi_q, float k, float disp) {
	b->id += id;
	b->iq += iq;
	b->psi_d += psi_d;
	b->psi_q += psi_q;
	b->k += k;
	b->disp += disp;
	b->n++;
}

// Where the current along the lobe passed the middle current of a bin in the
// last sample, the sample interpolated to it goes into that bin, by polarity
// and by rising or falling current. Each lobe so gives each bin that it
// reaches one sample of each, see sat_add. Both currents are along the lobe
// of this sample, as where the lobes turn around the current of the last one
// along its own lobe and this one along the next made crossings of the
// lowest bins that the current never had. A bin within half a step of the
// peak is crossed only where the current turns, in some lobes, and with 16
// bins its flux was off by two thirds.
static void bin_sample(sat_run_t *r, float id, float iq, float last, float par, float s, float dpd, float dpq) {
	float scale = r->n_bins / (1.1f * r->peak);
	float a = last * scale - .5f, b = par * scale - .5f;
	int c = (s < 0.f ? 2 : 0) + (b < a ? 1 : 0);
	int lo = (int)floorf(fminf(a, b)) + 1, hi = (int)floorf(fmaxf(a, b));
	int top = (int)((r->peak - .5f * r->step) * scale - .5f);
	float did = id - r->last_id, diq = iq - r->last_iq;
	for (int m = lo < 0 ? 0 : lo; m <= hi && m <= top && m < r->n_bins; m++) {
		// The part of the step that is still to come after the middle of the bin
		float g = (b - m) / (b - a);
		bin_add(&r->bins[c][m], id - g * did, iq - g * diq, r->psi_d - g * dpd, r->psi_q - g * dpq,
				r->k - g, r->disp - g * r->vel);
	}
}

// One sample of the swing measurement, see sat_swing: the mean of the voltage
// across the align current, less the resistance, over the first third of the
// window, and then the flux of that voltage without its mean. The q winding is
// shorted, so the current that the swing drives in it carries part of the
// flux.
static void swing_sample(sat_run_t *r, int n, float iq, float vq) {
	sat_swing_t *s = &r->swing;
	int j = n - (r->n_hold - 1 - s->n0 - s->n);
	if (s->n0 == 0 || j < 0) {
		return;
	}
	if (j > 0) {
		float v = .5f * (s->vq + vq) - .5f * r->r * (iq + s->iq);
		if (j <= s->n0) {
			s->v0 += v / s->n0;
		} else if (j <= s->n0 + s->n) {
			s->psi += (v - s->v0) * r->dt;
			float y = s->psi - r->lq * iq, t = (float)(j - s->n0) - .5f * s->n;
			s->t += t;
			s->p += y;
			s->tt += t * t;
			s->pp += y * y;
			s->tp += t * y;
			s->m++;
		}
	}
	s->vq = vq;
	s->iq = iq;
}

// The align current turns the d axis of the rotor to the position and holds it
// there, with the q winding shorted, which damps the swing of the rotor. It
// starts off the axis, so that a rotor opposite the current does not stay.
static void align(sat_run_t *r, int n, float ia, float ib, float *alpha, float *beta) {
	float level = r->align, angle = 0.f;
	int len = r->n_ramp;
	if (r->stage == UP) {
		float u = (float)n / r->n_up, g = u * u * (3.f - 2.f * u);
		level *= g;
		angle = r->via + (r->from - r->via) * (1.f - g);
		len = r->n_up;
	} else if (r->stage < HOLD) {
		int j = r->stage - TURN;
		float u = (float)n / r->n_turn[j], g = u * u * (3.f - 2.f * u);
		angle = r->turn[j] + (r->turn[j + 1] - r->turn[j]) * g;
		len = r->n_turn[j];
	} else if (r->stage == HOLD) {
		len = r->n_hold;
	} else {
		level *= 1.f - (float)(n + 1) / r->n_ramp;
	}
	float sn, cs;
	utils_fast_sincos_call(angle, &sn, &cs);
	float ea = level * cs - ia, eb = level * sn - ib;
	r->int_a += r->ki * ea;
	*alpha = r->int_a + r->kp * ea;
	if (r->stage < HOLD) {
		r->int_b += r->ki * eb;
		*beta = r->int_b + r->kp * eb;
	}
	// The hold, and the swing measurement at its end, start over when the
	// rotor has been locked
	if (r->stage == HOLD && r->lock) {
		r->tick = 0;
	} else if (n + 1 >= len) {
		do {
			r->stage++;
		} while (r->stage < HOLD && r->n_turn[r->stage - TURN] == 0);
		r->tick = 0;
	}
}

bool sat_waiting(const sat_run_t *r) {
	return r->lock && r->stage == HOLD;
}

__attribute__((cold)) sat_result sat_step(sat_run_t *r, float ia, float ib, float va, float vb,
		float *alpha, float *beta) {
	*alpha = *beta = 0.f;
	int n = r->tick++;
	if (r->stage < SETTLE) {
		to_rotor(r, &ia, &ib);
		if (r->stage == HOLD) {
			to_rotor(r, &va, &vb);
			swing_sample(r, n, ib, vb);
		}
		align(r, n, ia, ib, alpha, beta);
		to_stator(r, alpha, beta);
		utils_saturate_vector_2d_call(alpha, beta, r->voltage);
		return SAT_MEASURING;
	}
	if (r->stage == SETTLE) {
		to_rotor(r, &ia, &ib);
		volts(r, ia, ib, -.5f * ia, -.5f * ib, 0.f, 0.f, alpha, beta);
		if (n + 1 >= SAT_SETTLE) {
			r->stage = RUN;
			r->tick = 0;
		}
		return SAT_MEASURING;
	}

	// The dead time at the current that flowed. At the reference, which the
	// current lags or leads, its error turned sign where the lobes meet at zero
	// and left an offset in psi_d.
	float dx, dy;
	dead_volts(r, ia, ib, &dx, &dy);
	va -= dx;
	vb -= dy;
	to_rotor(r, &ia, &ib);
	to_rotor(r, &va, &vb);

	// Each lobe follows a triangle of current along the ray, up to the peak in
	// n_ramp samples and back in as many, so that all lobes are alike. The dead
	// time then cancels between the two of a polarity, which it does not when
	// a lobe ends past zero. This is the reference of this sample.
	int len = 2 * r->n_ramp, t = r->k - QUIET, lobe = t < 0 ? 0 : t < 4 * len ? t / len : 3;
	int u = t % len;
	float ref = t < 0 || t >= 4 * len ? 0.f : r->step * (u < r->n_ramp ? u : len - u);
	float s = r->order * lobe_sign[lobe], uq = s * r->uq, ud = (r->opposite ? s : 1.f) * r->ud;
	float par = ud * ia + uq * ib, last = ud * r->last_id + uq * r->last_iq;

	// The flux linkage v - R * i in the frame of the rotor, every sample from
	// the start of the run, with the voltage in force over the last sample
	if (r->k > 0) {
		float dpd = r->dt * (.5f * (r->last_vd + va) - .5f * r->r * (ia + r->last_id));
		float dpq = r->dt * (.5f * (r->last_vq + vb) - .5f * r->r * (ib + r->last_iq));
		r->psi_d += dpd;
		r->psi_q += dpq;
		// The inductance along the ray over that of the configuration, as it
		// falls with saturation, where its voltage drove the current 13 % past
		// the peak on a QS138 at 300 A
		float di = par - last;
		if (fabsf(di) > .5f * r->step) {
			float l = (ud * dpd + uq * dpq) / (di * (r->ld * r->ud * r->ud + r->lq * r->uq * r->uq));
			r->gain = fminf(1.5f, fmaxf(.2f, l));
		}
		// The torque of the last sample turns the rotor, without its constant factors
		r->vel += (r->pm + r->psi_d) * r->last_iq - r->psi_q * r->last_id;
		r->disp += r->vel;
		r->disp_max = fmaxf(r->disp_max, fabsf(r->disp));
		bin_sample(r, ia, ib, last, par, s, dpd, dpq);
		if (r->trace && r->trace_n < r->trace_len && (r->k - 1) % r->trace_step == 0) {
			float *p = r->trace[r->trace_n++];
			p[0] = (r->opposite ? s : 1.f) * ref;
			p[1] = r->ud * ia + r->uq * ib;
			p[2] = r->ud * ib - r->uq * ia;
			p[3] = r->ud * r->psi_d + r->uq * r->psi_q;
			p[4] = r->disp;
		}
	}
	r->i_max = fmaxf(r->i_max, sqrtf(ia * ia + ib * ib));
	r->last_vd = va;
	r->last_vq = vb;
	r->last_id = ia;
	r->last_iq = ib;
	r->k++;

	if (t < 0 || t >= 4 * len) {
		volts(r, ia, ib, -.5f * ia, -.5f * ib, 0.f, 0.f, alpha, beta);
		if (t >= 4 * len + QUIET) {
			r->n_end = r->k - 1;
			return SAT_COMPLETE;
		}
		return SAT_MEASURING;
	}
	// A current that does not follow, as at the voltage limit
	if (fabsf(ref - par) > .3f * r->peak) {
		return SAT_FAILED;
	}
	// The command steps the reference and takes out half of what the current
	// is off from it, as a voltage acts fully only from the sample after the
	// next. The current across the ray is taken out by half.
	float next = r->step * (u + 1 < r->n_ramp ? u + 1 : len - u - 1);
	float along = (next - ref + .5f * (ref - par)) * r->gain, mid = .5f * (ref + next);
	float perp = ud * ib - uq * ia;
	volts(r, ia, ib, along * ud + .5f * perp * uq, along * uq - .5f * perp * ud, mid * ud, mid * uq,
			alpha, beta);
	r->duty = fmaxf(r->duty, sqrtf(*alpha * *alpha + *beta * *beta) / r->voltage);
	return SAT_MEASURING;
}

// The swing that the measurement over the window saw: a line is fitted
// through the flux of the magnet that the turn of the rotor gives, as its
// offset is off by the part of a swing that the first third covers, and what
// remains is taken as a sine
float sat_swing(const sat_run_t *r) {
	const sat_swing_t *s = &r->swing;
	if (s->m <= 10) {
		return 0.f;
	}
	float m = s->m, mt = s->t / m, mp = s->p / m;
	float vt = s->tt / m - mt * mt, cov = s->tp / m - mt * mp;
	float res = s->pp / m - mp * mp - (vt > 0.f ? cov * cov / vt : 0.f);
	return sqrtf(2.f * fmaxf(res, 0.f)) / r->pm;
}

// A bin is kept with one rising and one falling sample from both lobes of its
// polarity. The errors that are odd in the current, from the resistance and
// the dead time, then put the flux of their mean where the line of the drift
// is, see sat_point, as does the timing of the voltage. A lobe alone leaves
// half of its dead time, 5 % of the flux on a QS138 at 72 V.
__attribute__((cold)) void sat_add(const sat_run_t *r, sat_ray_t *t) {
	for (int pol = 0; pol < 2; pol++) {
		for (int b = 0; b < SAT_BINS; b++) {
			const sat_bin_t *up = &r->bins[2 * pol][b], *down = &r->bins[2 * pol + 1][b];
			sat_point_t *p = &t->pt[pol][b];
			p->ok = up->n == 2 && down->n == 2;
			if (!p->ok) {
				continue;
			}
#define MEAN(x) (.5f * (up->x / up->n + down->x / down->n))
			p->id = MEAN(id);
			p->iq = MEAN(iq);
			p->psi_d = MEAN(psi_d);
			p->psi_q = MEAN(psi_q);
			p->k = MEAN(k);
			p->disp = MEAN(disp);
#undef MEAN
		}
	}
	t->peak = r->i_max;
	t->disp_max = r->disp_max;
	t->ramp_ms = r->n_ramp * r->dt * 1e3f;
	t->n = r->n_end;
	t->psi_d = r->psi_d;
	t->psi_q = r->psi_q;
	t->disp = r->disp;
}

// On the q axis the flux is odd in the current, so what the polarities differ
// by is error, and with the other errors cancelled that is the motion, which
// turns around with the order of the lobes. The flux of the negative polarity
// is scaled to the current of the positive one. With the motion in the line of
// the drift as well, flux and displacement still differ by k.
void sat_motion_add(const sat_ray_t *t, float *rw, float *ww) {
	float dq = t->psi_q / t->n, dx = t->disp / t->n;
	for (int b = 0; b < SAT_BINS; b++) {
		const sat_point_t *p = &t->pt[0][b], *q = &t->pt[1][b];
		if (p->ok && q->ok && q->iq < 0.f) {
			float scale = -p->iq / q->iq;
			float e = p->psi_q + scale * q->psi_q - dq * (p->k + scale * q->k);
			float w = p->disp + scale * q->disp - dx * (p->k + scale * q->k);
			*rw += e * w;
			*ww += w * w;
		}
	}
}

// The rotor turned by k * disp / pm from where it was aligned, which turns the
// flux of the bin, with the magnet flux, and its current by as much. Taking
// only the magnet flux out, psi_m * angle on the q axis, leaves psi_q * angle
// on the d axis, which at high current is as large as the cross saturation.
//
// At the end of the run the current is back at zero, so the flux there is the
// turn of the magnet flux and the drift, as from offsets of the current. The
// drift is taken out along a line from the start.
bool sat_point(const sat_ray_t *t, int pol, int b, float pm, float k, float *v) {
	const sat_point_t *p = &t->pt[pol][b];
	if (!p->ok) {
		return false;
	}
	float sn, cs, g = p->k / t->n;
	utils_fast_sincos_call(k * t->disp / pm, &sn, &cs);
	float psi_d = p->psi_d - g * (t->psi_d - pm * (cs - 1.f));
	float psi_q = p->psi_q - g * (t->psi_q - pm * sn);
	float d = pm + psi_d;
	utils_fast_sincos_call(k * p->disp / pm, &sn, &cs);
	v[0] = cs * p->id + sn * p->iq;
	v[1] = cs * p->iq - sn * p->id;
	v[2] = cs * d + sn * psi_q - pm;
	v[3] = cs * psi_q - sn * d;
	return true;
}
