// SPDX-License-Identifier: GPL-3.0-or-later
// Triangles of current along rays from the q axis toward negative d, as
// Standstill Saturation measures its flux map, but with one alignment and one
// run per ray, and ramps as fast as the voltage allows, as the rotor turns by
// the square of their time.
#include "sat_model.h"
#include "utils_math.h"
#include <math.h>

enum { ALIGN, HOLD, DOWN, SETTLE, RUN };

// Samples without current before and after the triangles, for the drift
#define QUIET 8
// Samples for the align current to decay before the integration
#define SETTLE_N 30

static const float ray_d[SAT_RAYS] = {0.f, -.70710678f, -1.f};
static const float ray_q[SAT_RAYS] = {1.f, .70710678f, 0.f};
// The q current of the lobes. Its integral and its first moment are zero, and
// the torque turns around with it, as psi_d is even in iq and psi_q odd, so the
// rotor ends near where it started. With the d current turned around as well
// the reluctance torque would not, and would turn the rotor by 10 degrees on
// the ray at 45 degrees.
static const float lobe_sign[4] = {1.f, -1.f, -1.f, 1.f};

__attribute__((cold)) bool sat_begin(sat_run_t *r, int ray, float dt, float current, float voltage,
		float dead, float ld, float lq, float pm, float resistance) {
	if (!(ray >= 0 && ray < SAT_RAYS && dt > 0.f && current > 0.f && voltage > 0.f &&
			ld > 0.f && lq > 0.f && pm > 0.f && resistance > 0.f)) {
		return false;
	}
	*r = (sat_run_t){.ray = ray, .dt = dt, .r = resistance, .ld = ld, .lq = lq, .pm = pm, .voltage = voltage,
			.dead = dead, .gain = 1.f, .ud = ray_d[ray], .uq = ray_q[ray], .kp = .15f * ld / dt, .ki = .15f * resistance};
	// As the flux calibration aligns, see foc_flux_begin
	r->align = fminf(.48f * current, .5f * voltage / resistance);
	if (lq > ld) {
		r->align = fminf(r->align, .39f * pm / (lq - ld));
	}
	// The d current at most .6 of the current, about what MTPA and field
	// weakening need, as negative d current works against the magnets
	r->peak = -r->ud > .1f ? fminf(.85f * current, .6f * current / -r->ud) : .85f * current;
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
	if (r->n_ramp < 8) {
		r->n_ramp = 8;
	}
	r->step = r->peak / r->n_ramp;
	int ms = (int)(.001f / dt + .5f);
	r->n_align = 250 * ms;
	r->n_hold = 500 * ms;
	return r->align > .02f * current;
}

static float soft_sign(float x) {
	return x > 1.f ? 1.f : x < -1.f ? -1.f : x;
}

// The voltage that the dead time takes from the bridge at the current a, b,
// as the firmware compensates it. The signs of the phase currents turn over
// one step of the ramps, as the ripple turns them near zero. On a motor of
// 10 uH it is more than the ramps need, and its integral over a lobe more
// than the flux.
static void dead_volts(const sat_run_t *r, float a, float b, float *x, float *y) {
	float w = 1.f / r->step;
	float sa = soft_sign(a * w), sb = soft_sign((-.5f * a + SQRT3_BY_2 * b) * w);
	float sc = soft_sign((-.5f * a - SQRT3_BY_2 * b) * w);
	*x = r->dead * (1.f / 3.f) * (2.f * sa - sb - sc);
	*y = r->dead * ONE_BY_SQRT3 * (sb - sc);
}

// The voltage that moves the current by dd and dq in one sample, with the
// dead time at the current a, b
static void volts(const sat_run_t *r, float ia, float ib, float dd, float dq, float a, float b,
		float *alpha, float *beta) {
	float x, y;
	dead_volts(r, a, b, &x, &y);
	*alpha = r->r * ia + r->ld * dd / r->dt + x;
	*beta = r->r * ib + r->lq * dq / r->dt + y;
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
// reaches one sample of each, see sat_add.
static void bin_sample(sat_run_t *r, float id, float iq, float par, float s, float dpd, float dpq) {
	float scale = SAT_BINS / (1.1f * r->peak);
	float a = r->last_par * scale - .5f, b = par * scale - .5f;
	int c = (s < 0.f ? 2 : 0) + (b < a ? 1 : 0);
	int lo = (int)floorf(fminf(a, b)) + 1, hi = (int)floorf(fmaxf(a, b));
	float did = id - r->last_id, diq = iq - r->last_iq;
	for (int m = lo < 0 ? 0 : lo; m <= hi && m < SAT_BINS; m++) {
		// The part of the step that is still to come after the middle of the bin
		float g = (b - m) / (b - a);
		bin_add(&r->bins[c][m], id - g * did, iq - g * diq, r->psi_d - g * dpd, r->psi_q - g * dpq,
				r->k - g, r->disp - g * r->vel);
	}
}

// The align current turns the d axis of the rotor to phase A and holds it
// there, with the q winding shorted, which damps the swing of the rotor. It
// starts off the axis, so that a rotor opposite the current does not stay.
static void align(sat_run_t *r, int n, float ia, float ib, float *alpha, float *beta) {
	float level = r->align, angle = 0.f;
	if (r->stage == ALIGN) {
		float u = (float)n / r->n_align, g = u * u * (3.f - 2.f * u);
		level *= g;
		angle = .5f * (1.f - g);
	} else if (r->stage == DOWN) {
		level *= 1.f - (float)(n + 1) / r->n_ramp;
	}
	float sn, cs;
	utils_fast_sincos_call(angle, &sn, &cs);
	float ea = level * cs - ia, eb = level * sn - ib;
	r->int_a += r->ki * ea;
	*alpha = r->int_a + r->kp * ea;
	if (r->stage == ALIGN) {
		r->int_b += r->ki * eb;
		*beta = r->int_b + r->kp * eb;
	}
	utils_saturate_vector_2d_call(alpha, beta, r->voltage);
	int len = r->stage == ALIGN ? r->n_align : r->stage == HOLD ? r->n_hold : r->n_ramp;
	if (n + 1 >= len) {
		r->stage++;
		r->tick = 0;
	}
}

__attribute__((cold)) sat_result sat_step(sat_run_t *r, float ia, float ib, float va, float vb,
		float *alpha, float *beta) {
	*alpha = *beta = 0.f;
	int n = r->tick++;
	if (r->stage < SETTLE) {
		align(r, n, ia, ib, alpha, beta);
		return SAT_MEASURING;
	}
	if (r->stage == SETTLE) {
		volts(r, ia, ib, -.5f * ia, -.5f * ib, 0.f, 0.f, alpha, beta);
		if (n + 1 >= SETTLE_N) {
			r->stage = RUN;
			r->tick = 0;
		}
		return SAT_MEASURING;
	}

	// Each lobe follows a triangle of current along the ray, up to the peak in
	// n_ramp samples and back in as many, so that all lobes are alike. The dead
	// time then cancels between the two of a polarity, which it does not when
	// a lobe ends past zero. This is the reference of this sample.
	int len = 2 * r->n_ramp, t = r->k - QUIET, lobe = t < 0 ? 0 : t < 4 * len ? t / len : 3;
	int u = t % len;
	float ref = t < 0 || t >= 4 * len ? 0.f : r->step * (u < r->n_ramp ? u : len - u);
	float s = lobe_sign[lobe], uq = s * r->uq;
	float par = r->ud * ia + uq * ib, dx, dy;
	// The dead time at the current that flowed. At the reference, which the
	// current lags or leads, its error turned sign where the lobes meet at zero
	// and left an offset in psi_d.
	dead_volts(r, ia, ib, &dx, &dy);
	va -= dx;
	vb -= dy;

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
		float di = par - r->ud * r->last_id - uq * r->last_iq;
		if (fabsf(di) > .5f * r->step) {
			float l = (r->ud * dpd + uq * dpq) / (di * (r->ld * r->ud * r->ud + r->lq * r->uq * r->uq));
			r->gain = fminf(1.5f, fmaxf(.2f, l));
		}
		// The torque of the last sample turns the rotor, without its constant factors
		r->vel += (r->pm + r->psi_d) * r->last_iq - r->psi_q * r->last_id;
		r->disp += r->vel;
		r->disp_max = fmaxf(r->disp_max, fabsf(r->disp));
		bin_sample(r, ia, ib, par, s, dpd, dpq);
	}
	r->i_max = fmaxf(r->i_max, sqrtf(ia * ia + ib * ib));
	r->last_par = par;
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
	float perp = r->ud * ib - uq * ia;
	volts(r, ia, ib, along * r->ud + .5f * perp * uq, along * uq - .5f * perp * r->ud, mid * r->ud, mid * uq,
			alpha, beta);
	return SAT_MEASURING;
}

// A bin is kept with one rising and one falling sample from both lobes of its
// polarity. The errors that are odd in the current, from the resistance and
// the dead time, then put the flux of their mean where the line of the drift
// is, see sat_point, as does the timing of the voltage. A lobe alone leaves
// half of its dead time, 5 % of the flux on a QS138 at 72 V.
__attribute__((cold)) void sat_add(const sat_run_t *r, sat_map_t *m) {
	sat_ray_t *t = &m->ray[r->ray];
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
	if (r->ray != 0) {
		return;
	}
	// On the q axis the flux is odd in the current, so what the polarities
	// differ by is error, and with the other errors cancelled that is the
	// motion, which turns around with the order of the lobes. The flux of the
	// negative polarity is scaled to the current of the positive one. With the
	// motion in the line of the drift as well, flux and displacement still
	// differ by k.
	float dq = t->psi_q / t->n, dx = t->disp / t->n;
	for (int b = 0; b < SAT_BINS; b++) {
		const sat_point_t *p = &t->pt[0][b], *q = &t->pt[1][b];
		if (p->ok && q->ok && q->iq < 0.f) {
			float scale = -p->iq / q->iq;
			float e = p->psi_q + scale * q->psi_q - dq * (p->k + scale * q->k);
			float w = p->disp + scale * q->disp - dx * (p->k + scale * q->k);
			m->rw += e * w;
			m->ww += w * w;
		}
	}
}

float sat_motion(const sat_map_t *m) {
	return m->ww > 0.f ? m->rw / m->ww : 0.f;
}

// The rotor turned by k * disp / pm from where it was aligned, which turns the
// flux of the bin, with the magnet flux, and its current by as much. Taking
// only the magnet flux out, psi_m * angle on the q axis, leaves psi_q * angle
// on the d axis, which at high current is as large as the cross saturation.
//
// At the end of the run the current is back at zero, so the flux there is the
// turn of the magnet flux and the drift, as from offsets of the current. The
// drift is taken out along a line from the start.
bool sat_point(const sat_map_t *m, int j, int pol, int b, float pm, float k, float *v) {
	const sat_ray_t *t = &m->ray[j];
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
