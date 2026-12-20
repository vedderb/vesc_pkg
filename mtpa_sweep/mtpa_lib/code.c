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

#define MAX_POINTS			64
#define MAX_PULSES			400
#define SPEED_BAND			0.1
#define REVERSE_RAMP_TIME	0.05
#define SPIN_UP_TIME		3.0
#define SETTLE_TIME			0.5

enum {
	STATE_IDLE = 0,
	STATE_START,
	STATE_RUNNING,
	STATE_DONE,
	STATE_STOPPED = -1,
	STATE_FAULT = -2,
	STATE_NO_SPEED = -3,
	STATE_NO_FIRMWARE = -4,
};

typedef struct {
	float angle, id, iq, psi_d, psi_q, torque, acc, duty_max, rejected, v_in_min, v_in_max;
} point_t;

// Sums of one pulse. Written in the control loop interrupt, so it only adds.
typedef struct {
	int n;
	uint32_t t0;
	float id, iq, vd, vq, w, t, tt, tw, time, duty_max, v_in_min, v_in_max;
} sums_t;

typedef struct {
	float current, erpm, angle_start, angle_end, angle_step, t_pulse, t_settle;
	int pairs;
	bool search, hold;
	float dir, id_now, iq_now, rpm_rate, pos_scale, pos_last;

	volatile bool sampling;
	sums_t s;

	volatile int state;
	volatile int points;
	point_t res[MAX_POINTS];
	lib_thread thread;
} data;

static void pwm_cb(void) {
	data *d = (data*)ARG;
	if (!d->sampling) {
		return;
	}

	sums_t *s = &d->s;
	// The speed from the change of the position, as the speed estimate jumped at high current with an
	// encoder, so that both fluxes of a pulse came out up to 4 % high. The first sample only starts it.
	const float pos = VESC_IF->mc_get_pid_pos_now();
	if (s->n == 0) {
		s->t0 = VESC_IF->timer_time_now();
	} else {
		const float t = s->n;
		const float w = remainderf(pos - d->pos_last, 360.0) * d->pos_scale * (M_PI / 180.0);
		s->w += w;
		s->t += t;
		s->tt += t * t;
		s->tw += t * w;
		s->time = VESC_IF->timer_seconds_elapsed_since(s->t0);
	}
	d->pos_last = pos;
	s->id += VESC_IF->foc_get_id();
	s->iq += VESC_IF->foc_get_iq();
	// The filter of foc_get_vd at low speed turns the voltage by a few degrees, which moves vd into psi_q
	s->vd += VESC_IF->foc_get_vd_raw();
	s->vq += VESC_IF->foc_get_vq_raw();
	s->duty_max = fmaxf(s->duty_max, fabsf(VESC_IF->mc_get_duty_cycle_now()));
	const float v_in = VESC_IF->mc_get_input_voltage_filtered();
	s->v_in_min = fminf(s->v_in_min, v_in);
	s->v_in_max = fmaxf(s->v_in_max, v_in);
	s->n++;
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

// Runs one pulse at constant currents and returns the means, with w as the speed and acc as the
// slope of the speed over the pulse from a linear fit, both in rad/s electrical.
static void set_currents(data *d, float id, float iq) {
	// Commands from libraries do not reset the timeout, which would brake the motor and ignore them
	VESC_IF->timeout_reset();
	VESC_IF->foc_set_id_override(true, id);
	VESC_IF->mc_set_current(iq);
	// Otherwise the motor is released when iq is below the minimum current, close to 90 degrees
	VESC_IF->mc_set_current_off_delay(2.0 * d->t_pulse);
}

/*
 * Waits for seconds, or returns false as soon as it is stopped or faults. Sleeps rather than spinning
 * as timer_sleep does, which held LispBM, one priority lower, for a whole sweep, so that a stop was only
 * read after it.
 */
static bool wait_for(data *d, float seconds) {
	const uint32_t start = VESC_IF->timer_time_now();
	while (VESC_IF->timer_seconds_elapsed_since(start) < seconds) {
		if (aborted(d)) {
			return false;
		}
		VESC_IF->sleep_us(100);
	}
	return true;
}

static bool pulse(data *d, float id, float iq, sums_t *m, float *acc) {
	// A step of the torque from one direction to the other shakes the motor
	if (iq * d->iq_now <= 0.0) {
		for (int i = 1;i < 10;i++) {
			set_currents(d, d->id_now + (id - d->id_now) * i / 10.0, d->iq_now + (iq - d->iq_now) * i / 10.0);
			if (!wait_for(d, REVERSE_RAMP_TIME / 10.0)) {
				return false;
			}
		}
	}
	d->id_now = id;
	d->iq_now = iq;
	set_currents(d, id, iq);
	if (!wait_for(d, d->t_settle)) {
		return false;
	}

	d->s = (sums_t){0};
	d->s.v_in_min = 1e9;
	d->sampling = true;
	const bool done = wait_for(d, d->t_pulse - d->t_settle);
	d->sampling = false;

	const sums_t s = d->s;
	if (!done || s.n < 10 || aborted(d)) {
		return false;
	}

	const float n = s.n;
	// The speed has the n - 1 changes of the position between the first and the last sample
	const float k = n - 1.0;
	const float ts = s.time / k;
	*m = s;
	m->id /= n; m->iq /= n; m->vd /= n; m->vq /= n;
	m->w = s.w / s.time;
	*acc = (k * s.tw - s.t * s.w) / (k * s.tt - s.t * s.t) / (ts * ts);
	return true;
}

/*
 * Pulses of positive and negative torque at the same current angle, chosen to hold the speed. With
 * opposite iq the resistance and dead time voltages cancel between them:
 * vq = R * iq + w * psi_d and vd = R * id - w * psi_q, with psi_q odd and psi_d even in iq.
 * The speed slopes give the torque over the inertia, with the friction cancelling.
 */
static bool measure_angle(data *d, float angle, point_t *p) {
	const float id = -d->current * sinf(angle * (M_PI / 180.0));
	const float iq_abs = d->current * cosf(angle * (M_PI / 180.0));

	float a_vq[2] = {0}, a_vd[2] = {0}, a_w[2] = {0}, a_acc[2] = {0}, a_id[2] = {0}, a_iq[2] = {0};
	int cnt[2] = {0};
	int rejected = 0;
	float duty_max = 0.0, v_in_min = 1e9, v_in_max = 0.0;

	for (int i = 0;i < MAX_PULSES;i++) {
		if (cnt[0] >= d->pairs && cnt[1] >= d->pairs) {
			break;
		}

		// The torque only reverses when the speed leaves the band, as reversing every pulse shakes the motor.
		// That is the speed predicted from the last pulse for when the next one has reversed the torque, as
		// with the speed now it ran far past the band at high torque, where most pulses were left out. With
		// the speed held by a load motor every pulse reverses, so that both directions see the same speed.
		const float rpm = VESC_IF->mc_get_rpm() + d->rpm_rate * (d->t_pulse + 0.5 * REVERSE_RAMP_TIME);
		const float band = SPEED_BAND * fabsf(d->erpm);
		if (d->hold) {
			d->dir = -d->dir;
		} else if (rpm > d->erpm + band) {
			d->dir = -1.0;
		} else if (rpm < d->erpm - band) {
			d->dir = 1.0;
		}
		const float dir = d->dir;
		sums_t m;
		float acc;
		if (!pulse(d, id, dir * iq_abs, &m, &acc)) {
			return false;
		}
		d->rpm_rate = acc * (60.0 / (2.0 * M_PI));

		v_in_min = fminf(v_in_min, m.v_in_min);
		v_in_max = fmaxf(v_in_max, m.v_in_max);

		// The speed stays within the band, so a mean far outside it is a bad speed estimate, which
		// happened sensorless at high current. The fluxes are the voltages over the speed.
		if (fabsf(m.w * (60.0 / (2.0 * M_PI)) - d->erpm) > 2.0 * band) {
			rejected++;
			continue;
		}

		// In the motor frame, as id, iq, vd and vq are, which differs from the RPM and the current
		// command when the motor direction is inverted.
		const float frame = m.iq * dir > 0.0 ? 1.0 : -1.0;
		const int k = m.iq > 0.0 ? 0 : 1;
		a_vq[k] += m.vq;
		a_vd[k] += m.vd;
		a_w[k] += frame * m.w;
		a_acc[k] += frame * acc;
		a_id[k] += m.id;
		a_iq[k] += fabsf(m.iq);
		cnt[k]++;
		duty_max = fmaxf(duty_max, m.duty_max);
	}

	if (cnt[0] < d->pairs || cnt[1] < d->pairs) {
		d->state = STATE_NO_SPEED;
		return false;
	}

	for (int k = 0;k < 2;k++) {
		// The sums divided rather than the ratios of each pulse averaged, as one pulse with a low speed
		// estimate dominated the mean of the ratios
		a_vq[k] /= a_w[k]; a_vd[k] /= a_w[k];
		a_acc[k] /= cnt[k]; a_id[k] /= cnt[k]; a_iq[k] /= cnt[k];
	}

	const float pole_pairs = VESC_IF->get_cfg_int(CFG_PARAM_si_motor_poles) / 2.0;
	p->angle = angle;
	p->id = (a_id[0] + a_id[1]) / 2.0;
	p->iq = (a_iq[0] + a_iq[1]) / 2.0;
	p->psi_d = (a_vq[0] + a_vq[1]) / 2.0;
	p->psi_q = (a_vd[1] - a_vd[0]) / 2.0;
	p->torque = 1.5 * pole_pairs * (p->psi_d * p->iq - p->psi_q * p->id);
	// The load motor takes the torque, so the acceleration says nothing about it
	p->acc = d->hold ? 0.0 : (a_acc[0] - a_acc[1]) / 2.0;
	p->duty_max = duty_max;
	p->rejected = rejected;
	p->v_in_min = v_in_min;
	p->v_in_max = v_in_max;
	return true;
}

// The speed setpoint ramps from the speed now, which also keeps a motor that is still coasting from
// the previous current, and the speed has to stay close for a while before measuring. A step to the
// speed was violent. With a load motor holding the speed this motor only waits for it.
static bool spin_up(data *d) {
	const float rpm_start = VESC_IF->mc_get_rpm();
	float settled = 0.0;
	for (float t = 0.0;t < SPIN_UP_TIME + 5.0;t += 0.01) {
		if (aborted(d)) {
			return false;
		}
		if (!d->hold) {
			VESC_IF->timeout_reset();
			VESC_IF->mc_set_pid_speed(rpm_start + (d->erpm - rpm_start) * fminf(t / SPIN_UP_TIME, 1.0));
		}
		VESC_IF->sleep_ms(10);

		const bool close = fabsf(VESC_IF->mc_get_rpm() - d->erpm) < 0.03 * fabsf(d->erpm);
		settled = (t >= SPIN_UP_TIME && close) ? settled + 0.01 : 0.0;
		if (settled >= SETTLE_TIME) {
			return true;
		}
	}

	d->state = STATE_NO_SPEED;
	return false;
}

static bool measure(data *d, float angle) {
	if (d->points >= MAX_POINTS || !measure_angle(d, angle, &d->res[d->points])) {
		return false;
	}
	d->points++;
	return true;
}

// At the voltage limit the currents and voltages do not follow the commands, so the search treats those
// points as having no torque. It then moves on to angles where more negative id lowers the voltage.
static float torque_at(data *d, int i) {
	const bool limited = d->res[i].duty_max > 0.98 * VESC_IF->get_cfg_float(CFG_PARAM_l_max_duty);
	return limited ? -1e9 : d->res[i].torque;
}

static float torque_last(data *d) {
	return torque_at(d, d->points - 1);
}

// Steps from the start angle towards higher torque until it drops, so that the maximum has a measured
// point on both sides, unless it is at a limit. Only needs a few angles for the MTPA angle.
static void search(data *d) {
	const float a0 = d->angle_start;
	const float s = d->angle_step;
	if (!measure(d, a0) || !measure(d, a0 + s)) {
		return;
	}

	float best = a0 + s;
	float dir = 1.0;
	float t_best = torque_last(d);
	if (t_best < torque_at(d, 0)) {
		best = a0;
		dir = -1.0;
		t_best = torque_at(d, 0);
	}

	for (float a = best + dir * s;a >= -0.001 && a <= d->angle_end + 0.001;a += dir * s) {
		if (!measure(d, a) || torque_last(d) < t_best) {
			break;
		}
		t_best = torque_last(d);
	}
}

static void sweep(data *d) {
	d->points = 0;
	d->dir = 1.0;
	d->id_now = 0.0;
	d->iq_now = 0.0;
	d->rpm_rate = 0.0;
	if (!spin_up(d)) {
		return;
	}

	VESC_IF->mc_set_pwm_callback(pwm_cb);
	if (d->search) {
		search(d);
	} else {
		for (float a = d->angle_start;a <= d->angle_end + 0.001;a += d->angle_step) {
			if (!measure(d, a)) {
				break;
			}
		}
	}
	VESC_IF->mc_set_pwm_callback(0);

	if (d->state == STATE_RUNNING) {
		d->state = STATE_DONE;
	}
}

static void thd(void *arg) {
	data *d = (data*)arg;

	while (!VESC_IF->should_terminate()) {
		if (d->state == STATE_START) {
			d->state = STATE_RUNNING;
			sweep(d);
			VESC_IF->foc_set_id_override(false, 0.0);
			VESC_IF->mc_release_motor();
		}
		VESC_IF->sleep_ms(10);
	}
}

static lbm_value ext_start(lbm_value *args, lbm_uint argn) {
	data *d = (data*)ARG;

	if (argn < 5 || argn > 10) {
		VESC_IF->lbm_set_error_reason("Format: (ext-mtpa-start current erpm angle-start angle-end angle-step optPairs optPulseMs optSearch optHold optPosScale)");
		return VESC_IF->lbm_enc_sym_eerror;
	}

	for (lbm_uint i = 0;i < argn && i < 7;i++) {
		if (!VESC_IF->lbm_is_number(args[i])) {
			return VESC_IF->lbm_enc_sym_terror;
		}
	}

	if (d->state == STATE_START || d->state == STATE_RUNNING) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	// The hooks came with firmware 8.00. Older firmware leaves the pointers at 0.
	if (!VESC_IF->foc_set_id_override || !VESC_IF->foc_get_vd_raw || !VESC_IF->foc_get_vq_raw) {
		d->state = STATE_NO_FIRMWARE;
		return VESC_IF->lbm_enc_sym_nil;
	}

	d->current = VESC_IF->lbm_dec_as_float(args[0]);
	d->erpm = VESC_IF->lbm_dec_as_float(args[1]);
	d->angle_start = VESC_IF->lbm_dec_as_float(args[2]);
	d->angle_end = VESC_IF->lbm_dec_as_float(args[3]);
	d->angle_step = fmaxf(VESC_IF->lbm_dec_as_float(args[4]), 0.1);
	d->pairs = argn > 5 ? VESC_IF->lbm_dec_as_i32(args[5]) : 10;
	d->t_pulse = (argn > 6 ? VESC_IF->lbm_dec_as_float(args[6]) : 20.0) * 1e-3;
	// Covers the current ramp and the current controllers after the step from one direction to the other
	d->t_settle = 0.25 * d->t_pulse;
	d->search = argn > 7 && !VESC_IF->lbm_is_symbol_nil(args[7]);
	d->hold = argn > 8 && !VESC_IF->lbm_is_symbol_nil(args[8]);
	// Electrical degrees per degree of the position
	d->pos_scale = argn > 9 ? VESC_IF->lbm_dec_as_float(args[9]) : 1.0;
	d->state = STATE_START;

	return VESC_IF->lbm_enc_sym_true;
}

static lbm_value ext_stop(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	if (d->state == STATE_START || d->state == STATE_RUNNING) {
		d->state = STATE_STOPPED;
	}
	return VESC_IF->lbm_enc_sym_true;
}

static lbm_value ext_state(lbm_value *args, lbm_uint argn) {
	(void)args; (void)argn;
	data *d = (data*)ARG;
	return VESC_IF->lbm_cons(VESC_IF->lbm_enc_i(d->state), VESC_IF->lbm_enc_i(d->points));
}

static lbm_value ext_result(lbm_value *args, lbm_uint argn) {
	data *d = (data*)ARG;

	if (argn != 1 || !VESC_IF->lbm_is_number(args[0])) {
		return VESC_IF->lbm_enc_sym_eerror;
	}

	const int i = VESC_IF->lbm_dec_as_i32(args[0]);
	if (i < 0 || i >= d->points) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	const point_t *p = &d->res[i];
	const float v[] = {p->angle, p->id, p->iq, p->psi_d, p->psi_q, p->torque, p->acc, p->duty_max,
		p->rejected, p->v_in_min, p->v_in_max};
	lbm_value res = VESC_IF->lbm_enc_sym_nil;
	for (int j = sizeof(v) / sizeof(v[0]) - 1;j >= 0;j--) {
		res = VESC_IF->lbm_cons(VESC_IF->lbm_enc_float(v[j]), res);
	}
	return res;
}

static void stop(void *arg) {
	data *d = (data*)arg;
	VESC_IF->mc_set_pwm_callback(0);
	VESC_IF->request_terminate(d->thread);
	if (d->state == STATE_RUNNING) {
		VESC_IF->foc_set_id_override(false, 0.0);
		VESC_IF->mc_release_motor();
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

	VESC_IF->lbm_add_extension("ext-mtpa-start", ext_start);
	VESC_IF->lbm_add_extension("ext-mtpa-stop", ext_stop);
	VESC_IF->lbm_add_extension("ext-mtpa-state", ext_state);
	VESC_IF->lbm_add_extension("ext-mtpa-result", ext_result);

	d->thread = VESC_IF->spawn(thd, 2048, "MTPA Sweep", d);

	return true;
}
