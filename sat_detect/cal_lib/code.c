// SPDX-License-Identifier: GPL-3.0-or-later
// Free-shaft calibrations of LC-HFI, of the saturated flux observer and of
// the saturation model, on the raw drive of the firmware. The firmware keeps the protection of the
// bridge. The drive here keeps the currents of each step of a calibration
// and the input voltage within what that step needs.
#include "vesc_c_if.h"
#include "hfi_calibration.h"
#include "foc_flux_calibration.h"
#include "sat_model.h"
#include "utils_math.h"
#include <string.h>

HEADER

// The firmware runs any motor type but DC as FOC, and FOC is 0 since firmware 8.00
#define MOTOR_TYPE_DC 1

enum { OP_LC_HFI = 1, OP_FLUX, OP_SAT };
enum { STATE_IDLE, STATE_START, STATE_RUNNING, STATE_DONE, STATE_FAILED };
// Result codes. 0 to 6 are those of hfi_calibrate.
enum {
	CODE_CONFIG = 7, // The motor configuration does not allow the calibration
	CODE_NOT_IDLE,
	CODE_TIMING,
	CODE_LIMIT,
	CODE_FAULT,
	CODE_TIMEOUT,
	CODE_NO_FIRMWARE, // The firmware has no raw drive
	CODE_UI // The UI stopped answering
};
// The check that ended a calibration with CODE_LIMIT or CODE_NOT_IDLE, as
// the code alone cannot tell the user what to change
enum {
	WHY_FIRMWARE = 1, // The raw drive of the firmware, with the bus, the largest sum of the phase currents and their RMS
	WHY_BUS, // The bus and its value at the start
	WHY_CURRENT, // The current and its limit
	WHY_DRIVE, // The current asked for and the estimated current
	WHY_ROOM, // The voltage left for the probe pulses
	WHY_VOLTAGE, // The voltage asked for and the most that the firmware takes
	WHY_LOW, // The current and the least that the current sensors resolve
	WHY_START, // The firmware did not start the drive, with the speed then
	WHY_FIRST, // The firmware did not switch on the bridge as its idle current was too high, with the speed then
	WHY_SETTLE, // The rotor did not come to rest after a sequence, with the last and the largest speed
	WHY_TURNED, // The rotor turned during a ray, with the turn and the most that is corrected, in electrical degrees
	WHY_SLIPPED // The rotor turned without the torque of the drive, with the turn and the most allowed, in electrical degrees
};

// The correction of the rotor motion in the saturation model is of first
// order, and takes only the torque of the drive. Cogging, or a rotor that
// swings on from the alignment, turns the flux of the magnet uncorrected.
#define SAT_MAX_TURN 10.f
#define SAT_MAX_SLIP 3.f

// The supply may move this far from its value at the start of a test.
// Parts of the voltage range for the current under load alone, and for
// that current and the carrier together.
#define BUS_SAG .89f
#define BUS_RISE 1.07f
#define OPEN_BASE(d) ((d)->cfg.low_side ? .40f : .65f)
#define OPEN_SPAN(d) ((d)->cfg.low_side ? .75f : .95f)
// The calibration stops when the UI has not been heard for this long
#define UI_TIMEOUT 1.f
// Samples of each ramp of q current in the trace of the flux test
#define TRACE_N 120

typedef struct {
	float i, flux, n;
} trace_point_t;

// One ramp of q current. Every step-th sample is kept, and the step
// doubles when the trace is full. The last two samples give the flux
// at the end of the ramp, where the current has gone back to zero.
typedef struct {
	trace_point_t pt[TRACE_N], last, before;
	int count, step;
} trace_t;

typedef struct {
	// Motor configuration, from the start
	float f_zv, l, ld_lq_diff, r, pm, kp, ki, mag_vd_max, max_duty, limit, abs_max, dt_us;
	int motor_type;

	lib_thread thread;
	volatile int state, op, code, sequences;
	volatile bool stop;
	volatile float ui_seen;

	foc_raw_info_t info;
	hfi_settings_t cfg;
	hfi_sat_t est;
	hfi_fixture_t fixture;
	union {
		uint32_t scratch[HFI_CAL_SCRATCH / 4];
		foc_flux_test_t flux;
	} mem;
	hfi_cal_points_t points;
	hfi_cal_t found;

	// Drive of one sequence
	hfi_step_t step;
	void *pattern;
	hfi_drive_t command;
	hfi_vec_t other;
	uint32_t settle, finish, brake_until, samples_ms;
	float span, bus, load, drive_current;
	float vd_int, vq_int;
	unsigned error;
	int why;
	float why_a, why_b, why_c;
	float sum2;
	uint32_t sums;

	// Results
	float peak2, angle, snr, saliency;
	float lq_percent, drop, k_motion;
	// Each calibration keeps only one of these
	union {
		trace_t trace[2];
		struct {
			sat_map_t map;
			sat_run_t run;
		} sat;
	};
} data;

static float min_l(float a, float b) {
	return a < b ? a : b;
}

static unsigned raw_code(int c) {
	switch (c) {
	case FOC_RAW_DONE: return HFI_CAL_OK;
	case FOC_RAW_STOPPED: return HFI_CAL_ABORTED;
	case FOC_RAW_NOT_IDLE: return CODE_NOT_IDLE;
	case FOC_RAW_TIMING: return CODE_TIMING;
	case FOC_RAW_LIMIT: return CODE_LIMIT;
	case FOC_RAW_TIMEOUT: return CODE_TIMEOUT;
	case FOC_RAW_CONFIG: return CODE_CONFIG;
	default: return c >= FOC_RAW_USER ? (unsigned)(c - FOC_RAW_USER) : CODE_FAULT;
	}
}

static bool ui_alive(const data *d) {
	return VESC_IF->system_time() - d->ui_seen < UI_TIMEOUT;
}

static unsigned guard(data *d) {
	if (d->stop || VESC_IF->should_terminate()) {
		return HFI_CAL_ABORTED;
	}
	if (VESC_IF->mc_get_fault() != FAULT_CODE_NONE) {
		return CODE_FAULT;
	}
	if (!ui_alive(d)) {
		return CODE_UI;
	}
	// The UI is the input of the motor while it runs the calibration
	VESC_IF->timeout_reset();
	return HFI_CAL_OK;
}

static void trace_add(trace_t *t, trace_point_t p) {
	t->before = t->last;
	t->last = p;
	if ((int)p.n % t->step) {
		return;
	}
	if (t->count == TRACE_N) {
		for (int k = 0; k < TRACE_N / 2; k++) {
			t->pt[k] = t->pt[2 * k];
		}
		t->count = TRACE_N / 2;
		t->step *= 2;
		if ((int)p.n % t->step) {
			return;
		}
	}
	t->pt[t->count++] = p;
}

// Take out the drift of the integrated flux, which the voltage error of
// the bridge gives. The flux is back at zero where the current is.
static void trace_close(trace_t *t) {
	float di = t->last.i - t->before.i;
	if (t->count < 2 || !(di < 0.f)) {
		t->count = 0;
		return;
	}
	float h = t->last.i / di;
	float n = t->last.n - h * (t->last.n - t->before.n);
	float flux = t->last.flux - h * (t->last.flux - t->before.flux);
	float closure = n > 0.f ? flux / n : 0.f;
	for (int k = 0; k < t->count; k++) {
		t->pt[k].flux -= closure * t->pt[k].n;
	}
}

static void note(data *d, int why, float a, float b) {
	d->why = why;
	d->why_a = a;
	d->why_b = b;
}

static unsigned limited(data *d, int why, float a, float b) {
	note(d, why, a, b);
	return CODE_LIMIT;
}

static bool bus_ok(const data *d, float bus) {
	return bus > BUS_SAG * d->bus && bus < BUS_RISE * d->bus;
}

static bool set(data *d, hfi_vec_t v, float v_bus) {
	int flags = d->cfg.low_side && d->op == OP_LC_HFI && d->est.status == HFI_ACQUIRING ? FOC_RAW_EARLY : 0;
	if (VESC_IF->foc_raw_set(v.x, v.y, flags)) {
		return true;
	}
	// The firmware limits the voltage to the filtered bus
	limited(d, WHY_VOLTAGE, sqrtf(v.x * v.x + v.y * v.y), d->span * v_bus);
	return false;
}

// The current controller of the firmware, at a duty of at most .08
static hfi_vec_t current_loop(data *d, float cs, float sn, float ia, float ib, float id_set, float iq_set, float bus) {
	float id = cs * ia + sn * ib, iq = cs * ib - sn * ia;
	float ed = id_set - id, eq = iq_set - iq;
	float ki_dt = d->ki * d->cfg.dt;
	d->vd_int += ed * ki_dt;
	d->vq_int += eq * ki_dt;
	float vd = d->vd_int + ed * d->kp, vq = d->vq_int + eq * d->kp;
	float max_v = ONE_BY_SQRT3 * min_l(.08f, d->max_duty) * bus;
	float max_vd = max_v * d->mag_vd_max;
	utils_truncate_number_abs(&vd, max_vd);
	utils_truncate_number_abs(&d->vd_int, max_vd);
	float max_vq = max_v * max_v - vd * vd;
	max_vq = max_vq > 0.f ? sqrtf(max_vq) : 0.f;
	utils_truncate_number_abs(&vq, max_vq);
	utils_truncate_number_abs(&d->vq_int, max_vq);
	return (hfi_vec_t){cs * vd - sn * vq, cs * vq + sn * vd};
}

// The open drive of the measurement under load. It reverses the q current
// within a few periods, so that a free rotor has no time to follow it.
static hfi_vec_t open_drive(data *d, float cs, float sn, float ia, float ib, float id, float iq, float most, float bus) {
	const hfi_settings_t *cfg = &d->cfg;
	float gain = .25f / cfg->dt;
	float ed = id - (cs * ia + sn * ib);
	float eq = iq - (cs * ib - sn * ia);
	float vd = d->r * id + gain * cfg->ld * ed;
	float vq = d->r * iq + gain * cfg->lq * eq;
	most = min_l(most, OPEN_BASE(d) * d->span * bus);
	float mag = sqrtf(vd * vd + vq * vq);
	if (mag > most) {
		vd *= most / mag;
		vq *= most / mag;
	}
	hfi_vec_t base = {cs * vd - sn * vq, sn * vd + cs * vq};
	// The dead time takes a voltage from each phase, against its current.
	// Without it a current that reverses stops short of where it was sent.
	// The signs of the current that was asked for do not turn with the carrier.
	float a = cs * id - sn * iq, b = sn * id + cs * iq;
	float sa = SIGN(a), sb = SIGN(-.5f * a + SQRT3_BY_2 * b), sc = SIGN(-.5f * a - SQRT3_BY_2 * b);
	float lost = d->dt_us * 1e-6f * d->f_zv * (2.f / 3.f) * bus;
	base.x += lost * (1.f / 3.f) * (2.f * sa - sb - sc);
	base.y += lost * ONE_BY_SQRT3 * (sb - sc);
	return base;
}

#define FAIL(code) (FOC_RAW_USER + (code))

// In the ADC interrupt, at each V0 and V7 sample
static int drive(void *arg, const foc_raw_sample_t *x) {
	data *d = arg;
	const hfi_settings_t *cfg = &d->cfg;
	const float *sample = x->currents;
	bool v7 = x->v7;
	uint32_t ticks = x->tick;
	if (ticks >= d->finish) {
		return FAIL(CODE_TIMEOUT);
	}
	hfi_drive_t p = ticks >= d->settle ? d->command : (hfi_drive_t){.mode = HFI_FORCE};
	bool open = p.mode == HFI_OPEN;
	bool probe = p.mode == HFI_PROBE || open;
	bool flux = d->op == OP_FLUX, sat = d->op == OP_SAT;
	// Braking starts with the last probe current still in the winding.
	// The response under load is measured at the whole load current,
	// with the carrier on top.
	float limit = (flux || sat ? .96f : probe || p.mode == HFI_END ? .90f : .49f) * cfg->current;
	if (open) {
		limit = min_l(1.25f * d->load, .98f * d->abs_max);
	}
	float bus = x->bus, v_bus = x->v_bus;
	// The firmware checks each sample before this one, and when it stops
	// the drive these are the last bus and the largest sum of the phase
	// currents that it passed
	d->why_a = bus;
	// The ramps of the saturation model swing the bus most, from 64 to 78 V
	// of 72 V on 1 mF at 200 A on a QS138 with a supply that does not sink.
	// It measures with the bus of each sample, and the firmware keeps that
	// within its input voltage limits.
	if (!sat && (!bus_ok(d, bus) || !bus_ok(d, v_bus))) {
		return FAIL(limited(d, WHY_BUS, bus_ok(d, bus) ? v_bus : bus, d->bus));
	}
	bool safe = limit < d->abs_max;
	float alpha = 0.f, beta = 0.f, norm2 = 0.f;
	if (sample) {
		alpha = (2.f * sample[0] - sample[1] - sample[2]) * (1.f / 3.f);
		beta = (sample[1] - sample[2]) * ONE_BY_SQRT3;
		norm2 = alpha * alpha + beta * beta;
		if (norm2 > d->peak2) {
			d->peak2 = norm2;
		}
		// The largest sum alone cannot tell an offset from rare spikes, as
		// the drive stops at the first sum over the limit
		float sum = fabsf(sample[0] + sample[1] + sample[2]);
		d->why_b = fmaxf(d->why_b, sum);
		d->sum2 += sum * sum;
		d->sums++;
		safe = safe && norm2 <= limit * limit && fabsf(sample[0]) < limit + 1.f &&
				fabsf(sample[1]) < limit + 1.f && fabsf(sample[2]) < limit + 1.f;
	}
	if (!safe) {
		return FAIL(limited(d, WHY_CURRENT, sqrtf(norm2), limit));
	}
	// A free, light rotor can coast through the next polarity check.
	// Hold the all-low zero vector briefly. Centered PWM at zero volts
	// leaves dead-time gaps at low current.
	if (p.mode == HFI_END) {
		if (ticks >= d->brake_until) {
			return FOC_RAW_DONE;
		}
		VESC_IF->foc_raw_set(0.f, 0.f, FOC_RAW_ZERO);
		return FOC_RAW_RUNNING;
	}
	// V7 writes its pending half before reducing the last scan
	if (v7 && !set(d, d->other, v_bus)) {
		return FOC_RAW_LIMIT;
	}
	if (sat) {
		if (!v7) {
			// The firmware limits the voltage to the filtered bus, which the ramps swing
			d->sat.run.voltage = .94f * d->span * v_bus;
			sat_result result = sat_step(&d->sat.run, alpha, beta, x->applied[0], x->applied[1],
					&d->other.x, &d->other.y);
			if (result != SAT_MEASURING) {
				// The ramps are set for the configured inductance and resistance
				return result == SAT_COMPLETE ? FOC_RAW_DONE : FAIL(CODE_CONFIG);
			}
			if (!set(d, d->other, v_bus)) {
				return FOC_RAW_LIMIT;
			}
		}
		return FOC_RAW_RUNNING;
	}
	if (flux) {
		if (!v7) {
			foc_flux_test_t *t = &d->mem.flux;
			foc_flux_result result = foc_flux_step(t, bus, alpha, beta, x->applied[0], x->applied[1],
					d->info.phase_volts ? x->measured[0] : 0.f, &d->other.x, &d->other.y);
			if (result != FLUX_MEASURING) {
				return result == FLUX_COMPLETE ? FOC_RAW_DONE : FAIL(HFI_CAL_WEAK);
			}
			if (t->stage == FOC_FLUX_SWING) {
				trace_add(&d->trace[t->sign < 0], (trace_point_t){t->prev, t->flux, t->tick - 1});
			}
			if (!set(d, d->other, v_bus)) {
				return FOC_RAW_LIMIT;
			}
		}
		return FOC_RAW_RUNNING;
	}
	hfi_sat_t *s = &d->est;
	if (probe) {
		if (v7) {
			if (sample) {
				hfi_sat_v7(s, cfg, sample);
			}
		} else if (!hfi_sat_v0(s, cfg, hfi_sat_clarke(sample[0], sample[1], sample[2]))) {
			return FAIL(HFI_CAL_WEAK);
		}
		if (v7 && s->status == HFI_TRACKING) {
			d->snr = s->snr;
			d->saliency = s->saliency;
			d->angle = s->angle;
		}
	}
	if (!v7) {
		float id = p.id, iq = p.iq, phase = p.angle;
		if (probe) {
			phase = s->angle;
			alpha = s->current.x;
			beta = s->current.y;
			if (s->status != HFI_TRACKING) {
				id = iq = 0.f;
			}
		}
		if (!(fabsf(phase) < 7.f && fabsf(alpha) < d->abs_max && fabsf(beta) < d->abs_max &&
				id * id + iq * iq <= (open ? 1.01f * d->load * d->load : .5f * cfg->current * cfg->current))) {
			return FAIL(limited(d, WHY_DRIVE, sqrtf(id * id + iq * iq), sqrtf(alpha * alpha + beta * beta)));
		}
		float sn, cs;
		utils_fast_sincos_call(phase, &sn, &cs);
		hfi_vec_t base = open ? open_drive(d, cs, sn, alpha, beta, id, iq, p.volts, v_bus) :
				current_loop(d, cs, sn, alpha, beta, id, iq, v_bus);
		hfi_vec_t up = base, down = base;
		if (probe) {
			// Allow for the fast sine/cosine norm and compare rounding.
			// Under load the shunts need a longer V0 to settle.
			float room = (open ? OPEN_SPAN(d) : .998f) * d->span * v_bus;
			room -= sqrtf(base.x * base.x + base.y * base.y);
			hfi_sat_pulse_mod(s, cfg, &up, &down, room, 1.f, 1.f, base.x, base.y, cs, sn);
			if (!hfi_sat_active(s)) {
				return FAIL(limited(d, WHY_ROOM, room, 0.f));
			}
		}
		d->other = down;
		if (!set(d, up, v_bus)) {
			return FOC_RAW_LIMIT;
		}
	} else if (ticks >= d->settle) {
		int k = (ticks - d->settle + 1) / 2;
		d->command = d->step(&d->fixture, d->pattern, k);
		if (d->command.mode == HFI_END) {
			d->brake_until = ticks + 110 * d->samples_ms;
		}
	}
	return FOC_RAW_RUNNING;
}

// One sequence of the calibration on the raw drive. The interrupt owns
// the drive state until the drive has ended.
static bool execute(hfi_fixture_t *fixture, hfi_step_t step, void *pattern) {
	data *d = fixture->context;
	d->other = (hfi_vec_t){0};
	d->vd_int = d->vq_int = 0.f;
	d->step = step;
	d->pattern = pattern;
	// The flux and saturation measurements have no sequence and pace themselves
	d->command = step ? step(fixture, pattern, 0) : (hfi_drive_t){.mode = HFI_FORCE};
	if (d->command.mode == HFI_END) {
		return false;
	}
	d->settle = d->command.mode == HFI_PROBE && d->est.status == HFI_ACQUIRING ? 32 : 0;
	// Allow a 1.874 s reposition, up to 1024 V0 samples (102.4 ms
	// at 20 kHz) and the 110 ms brake, including timer rounding.
	d->finish = (step ? 2150 : 3600) * d->samples_ms;
	d->error = guard(d);
	if (d->error) {
		return false;
	}
	// The timeout thread of the firmware clears an app timeout only on its
	// next pass after the reset in guard, and the raw drive refuses to start
	// before that. A motor at rest without input has always timed out.
	for (int i = 0; i < 5 && VESC_IF->timeout_has_timeout(); i++) {
		VESC_IF->sleep_ms(10);
	}
	d->sequences++;
	// The firmware does not say which of its limits stopped the drive. The
	// checks of the drive replace this when one of them stops it.
	limited(d, WHY_FIRMWARE, VESC_IF->mc_get_input_voltage_filtered(), 0.f);
	d->why_c = d->sum2 = 0.f;
	d->sums = 0;
	int code = VESC_IF->foc_raw_start(drive, d, d->drive_current);
	if (code != FOC_RAW_RUNNING) {
		d->error = raw_code(code);
		if (code == FOC_RAW_NOT_IDLE) {
			note(d, WHY_START, VESC_IF->mc_get_rpm(), 0.f);
		}
		return false;
	}
	float t0 = VESC_IF->system_time(), most = d->finish / (float)d->samples_ms * .001f + .012f;
	for (;;) {
		VESC_IF->sleep_ms(2);
		code = VESC_IF->foc_raw_state();
		if (code != FOC_RAW_RUNNING) {
			d->error = raw_code(code);
			if (code == FOC_RAW_NOT_IDLE) {
				note(d, WHY_FIRST, VESC_IF->mc_get_rpm(), 0.f);
			}
			break;
		}
		unsigned error = guard(d);
		if (!error && VESC_IF->system_time() - t0 > most) {
			error = CODE_TIMEOUT;
		}
		if (error) {
			VESC_IF->foc_raw_stop();
			d->error = error;
			break;
		}
	}
	d->why_c = d->sums ? sqrtf(d->sum2 / d->sums) : 0.f;
	// Give the undriven observer time to settle before the next test
	if (d->op != OP_FLUX && !d->error) {
		int stable = 0;
		float rpm = 0.f, fastest = 0.f;
		for (int i = 0; i < 75 && !d->error; i++) {
			VESC_IF->sleep_ms(10);
			d->error = guard(d);
			rpm = VESC_IF->mc_get_rpm();
			fastest = fmaxf(fastest, fabsf(rpm));
			stable = fabsf(rpm) < 10.f ? stable + 1 : 0;
			if (i >= 15 && stable >= 3) {
				break;
			}
		}
		if (!d->error && stable < 3) {
			d->error = CODE_NOT_IDLE;
			note(d, WHY_SETTLE, rpm, fastest);
		}
	}
	return !d->error;
}

// The profile keeps tenths of an amp. Use the same division as
// buffer_get_float16, as multiplication by 0.1f can put the saved
// reference one float above a valid current limit.
static float reference_current(float amps) {
	if (!(amps > 0.f && amps <= 3276.7f)) {
		return 0.f;
	}
	int tenths = (int)(amps * 10.f);
	float ref = tenths / 10.f;
	return ref > amps ? (tenths - 1) / 10.f : ref;
}

static bool supported(const data *d) {
	float ld = d->l - .5f * d->ld_lq_diff;
	float dt = 2.f / d->f_zv;
	return d->motor_type != MOTOR_TYPE_DC && d->f_zv >= 20000.f && d->f_zv <= 40000.f &&
			d->ld_lq_diff >= -.00995f * d->l && ld > 0.f && d->r > 0.f && d->pm > 0.f &&
			d->kp > 0.f && d->kp * dt < .55f * ld && d->ki > 0.f && d->ki * dt * dt < .10f * ld &&
			d->mag_vd_max > 0.f && d->max_duty > 0.f && d->dt_us >= 0.f;
}

static unsigned prepare(data *d) {
	if (!VESC_IF->foc_raw_info || !VESC_IF->foc_raw_start || !VESC_IF->foc_raw_set ||
			!VESC_IF->foc_raw_state || !VESC_IF->foc_raw_stop) {
		return CODE_NO_FIRMWARE;
	}
	if (!VESC_IF->foc_raw_info(&d->info) || !supported(d)) {
		return CODE_CONFIG;
	}
	float bus = VESC_IF->mc_get_input_voltage_filtered();
	d->bus = bus;
	// Keep all movement and watchdog durations in milliseconds, to the
	// nearest kHz.
	d->samples_ms = (uint32_t)(d->f_zv * .001f + .5f);
	d->span = d->info.span;
	d->cfg = (hfi_settings_t){.dt = d->info.dt, .ld = d->info.ld, .lq = d->info.lq, .flux = d->pm,
			.resistance = d->r, .low_side = !d->info.phase_shunts};
	if (fabsf((.5f * d->f_zv) * d->cfg.dt - 1.f) > 1e-5f) {
		return CODE_CONFIG;
	}
	float room = d->span * bus;
	bool hfi = d->op == OP_LC_HFI;
	float current = !hfi ? d->limit : reference_current(hfi_sat_reference(&d->cfg, d->limit, .805f * room));
	if (!(current >= 32.f * d->info.amps_per_count)) {
		return limited(d, WHY_LOW, current, 32.f * d->info.amps_per_count);
	}
	d->cfg.current = current;
	d->load = reference_current(d->limit);
	d->drive_current = !hfi ? current : d->load;
	if (d->op == OP_SAT) {
		return HFI_CAL_OK;
	}
	if (!hfi) {
		// A V0-only frame supplies both halves. Reserve modulation
		// headroom for bus ripple and the shunt settling window.
		return foc_flux_begin(&d->mem.flux, d->cfg.dt, current, .94f * room, d->cfg.ld,
				d->cfg.lq, d->cfg.flux, d->cfg.resistance) ? HFI_CAL_OK : CODE_CONFIG;
	}
	hfi_sat_defaults(&d->cfg, bus);
	hfi_sat_init(&d->est, &d->cfg, (hfi_cal_t){0});
	return hfi_sat_valid(&d->cfg, (hfi_cal_t){0}) ? HFI_CAL_OK : CODE_CONFIG;
}

static void run(data *d) {
	d->error = 0;
	d->peak2 = d->angle = d->snr = d->saliency = 0.f;
	d->lq_percent = d->drop = d->k_motion = 0.f;
	memset(&d->found, 0, sizeof(d->found));
	memset(&d->points, 0, sizeof(d->points));
	memset(d->trace, 0, sizeof(d->trace));
	if (d->op != OP_SAT) {
		d->trace[0].step = d->trace[1].step = 1;
	}
	unsigned code = prepare(d);
	if (!code) {
		d->fixture = (hfi_fixture_t){.state = &d->est, .cfg = &d->cfg, .execute = execute,
				.bus = d->bus, .load = d->load, .volts = OPEN_BASE(d) * d->span * d->bus,
				.carrier = (OPEN_SPAN(d) - OPEN_BASE(d)) * d->span * d->bus, .context = d,
				.scratch = d->mem.scratch, .points = &d->points};
		if (d->op == OP_LC_HFI) {
			code = hfi_calibrate(&d->fixture, &d->found);
			d->angle = d->est.angle;
			if (!code && !hfi_sat_valid(&d->cfg, d->found)) {
				code = HFI_CAL_UNSUPPORTED;
			}
		} else if (d->op == OP_SAT) {
			for (int j = 0; j < SAT_RAYS && !code && !d->error; j++) {
				if (!sat_begin(&d->sat.run, j, d->cfg.dt, d->cfg.current, .94f * d->span * d->bus,
						d->dt_us * 1e-6f * d->f_zv * (2.f / 3.f) * d->bus, d->cfg.ld, d->cfg.lq, d->pm, d->r)) {
					code = CODE_CONFIG;
				} else if (execute(&d->fixture, NULL, NULL)) {
					sat_add(&d->sat.run, &d->sat.map);
					d->k_motion = sat_motion(&d->sat.map);
					const sat_ray_t *t = &d->sat.map.ray[j];
					float turn = RAD2DEG_f(fabsf(d->k_motion * d->sat.run.disp_max) / d->pm);
					float slip = RAD2DEG_f(fabsf(utils_fast_atan2_call(t->psi_q, d->pm + t->psi_d) -
							d->k_motion * t->disp / d->pm));
					if (turn > SAT_MAX_TURN) {
						code = limited(d, WHY_TURNED, turn, SAT_MAX_TURN);
					} else if (slip > SAT_MAX_SLIP) {
						code = limited(d, WHY_SLIPPED, slip, SAT_MAX_SLIP);
					}
				}
			}
		} else if (execute(&d->fixture, NULL, NULL)) {
			if (!foc_flux_fit(&d->mem.flux, &d->lq_percent, &d->drop)) {
				code = HFI_CAL_WEAK;
			}
			trace_close(&d->trace[0]);
			trace_close(&d->trace[1]);
		}
		if (d->error) {
			code = d->error;
		} else if (!code) {
			code = guard(d);
		}
	}
	d->code = code;
	d->state = code ? STATE_FAILED : STATE_DONE;
}

static void thd(void *arg) {
	data *d = arg;
	while (!VESC_IF->should_terminate()) {
		if (d->state == STATE_START) {
			d->state = STATE_RUNNING;
			run(d);
		}
		VESC_IF->sleep_ms(10);
	}
}

static bool busy(const data *d) {
	return d->state == STATE_START || d->state == STATE_RUNNING;
}

static lbm_value float_list(const float *v, int n) {
	lbm_value res = VESC_IF->lbm_enc_sym_nil;
	for (int j = n - 1; j >= 0; j--) {
		res = VESC_IF->lbm_cons(VESC_IF->lbm_enc_float(v[j]), res);
	}
	return res;
}

#define START_ARGS 17

// (ext-cal-start op motor-type f-zv l ld-lq-diff r flux-linkage kp ki mag-vd-max max-duty
//  current-max current-max-scale current-min current-min-scale abs-current-max dead-time-us)
// op is 1 for LC-HFI, 2 for the flux observer and 3 for the saturation model. The rest is the motor configuration as conf-get
// returns it, with l and ld-lq-diff in uH, r in mOhm and flux-linkage in mWb.
static lbm_value ext_start(lbm_value *args, lbm_uint argn) {
	data *d = (data *)ARG;
	if (argn != START_ARGS) {
		VESC_IF->lbm_set_error_reason("Format: (ext-cal-start op motor-type f-zv l ld-lq-diff r flux-linkage kp ki "
				"mag-vd-max max-duty current-max current-max-scale current-min current-min-scale abs-current-max dead-time-us)");
		return VESC_IF->lbm_enc_sym_eerror;
	}
	float v[START_ARGS];
	for (lbm_uint i = 0; i < argn; i++) {
		if (!VESC_IF->lbm_is_number(args[i])) {
			return VESC_IF->lbm_enc_sym_terror;
		}
		v[i] = VESC_IF->lbm_dec_as_float(args[i]);
	}
	int op = (int)v[0];
	if (busy(d) || op < OP_LC_HFI || op > OP_SAT) {
		return VESC_IF->lbm_enc_sym_nil;
	}
	d->op = op;
	d->motor_type = (int)v[1];
	d->f_zv = v[2];
	// Divided, as a product with 1e-6f or 1e-3f misses the configured value more often
	d->l = v[3] / 1e6f;
	d->ld_lq_diff = v[4] / 1e6f;
	d->r = v[5] / 1e3f;
	d->pm = v[6] / 1e3f;
	d->kp = v[7];
	d->ki = v[8];
	d->mag_vd_max = v[9];
	d->max_duty = v[10];
	// The current limit of LC-HFI, which applies to both directions
	float high = v[11] * v[12], low = -v[13] * v[14];
	float drive = high > 0.f && v[15] > 0.f ? min_l(v[15], high) : 0.f;
	d->limit = low > 0.f ? min_l(drive, low) : 0.f;
	d->abs_max = v[15];
	d->dt_us = v[16];
	d->stop = false;
	d->code = 0;
	d->sequences = 0;
	d->ui_seen = VESC_IF->system_time();
	d->state = STATE_START;
	return VESC_IF->lbm_enc_sym_true;
}

static lbm_value ext_stop(lbm_value *args, lbm_uint argn) {
	(void)args;
	(void)argn;
	data *d = (data *)ARG;
	d->stop = true;
	return VESC_IF->lbm_enc_sym_true;
}

// The UI is there. Without it the calibration stops after UI_TIMEOUT.
static lbm_value ext_alive(lbm_value *args, lbm_uint argn) {
	(void)args;
	(void)argn;
	data *d = (data *)ARG;
	d->ui_seen = VESC_IF->system_time();
	return VESC_IF->lbm_enc_sym_true;
}

// (state code op progress). state is 0 idle, 1 and 2 busy, 3 done and 4
// failed. progress is the sequences of LC-HFI so far, the stage of the
// flux test or the ray of the saturation model.
static lbm_value ext_state(lbm_value *args, lbm_uint argn) {
	(void)args;
	(void)argn;
	data *d = (data *)ARG;
	float progress = d->op == OP_FLUX ? d->mem.flux.stage : d->op == OP_SAT ? d->sat.run.ray : d->sequences;
	const float v[] = {d->state, d->code, d->op, progress};
	return float_list(v, 4);
}

// The results of the last calibration.
// LC-HFI: (1 code invert bias floor load current cross0 cross1 slot angle peak snr saliency span places
//          ld lq bus why why-a why-b why-c)
// with bias, floor, cross and slot in percent, angle in degrees and span the largest q current of the
// profile over the load current, and places the angles of the rotor that the profile was measured at.
// Flux: (2 code lq-percent drop dead-time-us resistance measured current peak flux-linkage
//        secant-low secant-high motion ld lq bus why why-a why-b why-c resistance-phases)
// with the secants of Lq at .3 and .7 of current, in H, and resistance-phases from the voltage
// at the phases, 0 without phase filters.
// Saturation model: (3 code current align k-motion motion peak-q peak-45 peak-d ramp-q ramp-45 ramp-d ld lq bus
//                    why why-a why-b why-c)
// with k-motion the scale of the motion correction, motion the largest turn of the rotor in electrical degrees
// that it corrected, and the ramps in ms.
static lbm_value ext_result(lbm_value *args, lbm_uint argn) {
	(void)args;
	(void)argn;
	data *d = (data *)ARG;
	if (busy(d) || !d->op) {
		return VESC_IF->lbm_enc_sym_nil;
	}
	float peak = sqrtf(d->peak2);
	if (d->op == OP_LC_HFI) {
		const hfi_cal_t *c = &d->found;
		const float v[] = {d->op, d->code, c->invert, 100.f * c->bias, 100.f * c->floor, c->load,
				d->cfg.current, 100.f * c->cross[0], 100.f * c->cross[1], 100.f * c->slot,
				RAD2DEG_f(d->angle), peak, d->snr, d->saliency, hfi_sat_span(c->bias, c->floor),
				d->points.count, d->cfg.ld, d->cfg.lq, d->bus, d->why, d->why_a, d->why_b,
				d->why_c};
		return float_list(v, sizeof(v) / sizeof(v[0]));
	}
	if (d->op == OP_SAT) {
		const sat_ray_t *r = d->sat.map.ray;
		float most = 0.f;
		for (int j = 0; j < SAT_RAYS; j++) {
			most = fmaxf(most, fabsf(d->k_motion * r[j].disp_max) / d->pm);
		}
		const float v[] = {d->op, d->code, d->cfg.current, d->sat.run.align, d->k_motion, RAD2DEG_f(most),
				r[0].peak, r[1].peak, r[2].peak, r[0].ramp_ms, r[1].ramp_ms, r[2].ramp_ms, d->cfg.ld, d->cfg.lq,
				d->bus, d->why, d->why_a, d->why_b, d->why_c};
		return float_list(v, sizeof(v) / sizeof(v[0]));
	}
	const foc_flux_test_t *t = &d->mem.flux;
	const float v[] = {d->op, d->code, d->lq_percent, d->drop, t->dead_us, t->resistance, t->probe > 0.f,
			t->current, peak, d->pm, t->secant[0], t->secant[1], t->motion, d->cfg.ld, d->cfg.lq, d->bus,
			d->why, d->why_a, d->why_b, d->why_c, t->r_phases};
	return float_list(v, sizeof(v) / sizeof(v[0]));
}

// Point k of the plot data, nil past the end.
// LC-HFI: (x cross left) for each point of the profile, x the q current in parts of the largest.
// Flux: (iq psi-q) along the two ramps of q current, in A and Wb, positive ramp first.
// Saturation model: (ray id iq psi-d psi-q) for each bin, ray 0 to 2 at 0, 45 and 90 degrees from the q axis
// toward negative d, in A and Wb, with psi-d the change from the magnet flux.
static lbm_value ext_point(lbm_value *args, lbm_uint argn) {
	data *d = (data *)ARG;
	if (argn != 1 || !VESC_IF->lbm_is_number(args[0])) {
		return VESC_IF->lbm_enc_sym_eerror;
	}
	int k = VESC_IF->lbm_dec_as_i32(args[0]);
	if (busy(d) || k < 0) {
		return VESC_IF->lbm_enc_sym_nil;
	}
	if (d->op == OP_LC_HFI) {
		if (k >= HFI_SAT_POINTS || !d->points.count) {
			return VESC_IF->lbm_enc_sym_nil;
		}
		const float v[] = {d->points.x[k], d->points.cross[k], d->points.left[k]};
		return float_list(v, 3);
	}
	if (d->op == OP_SAT) {
		for (int j = 0; j < SAT_RAYS; j++) {
			for (int n = 0; n < 2 * SAT_BINS; n++) {
				float v[5] = {j};
				if (sat_point(&d->sat.map, j, n / SAT_BINS, n % SAT_BINS, d->pm, d->k_motion, v + 1) && k-- == 0) {
					return float_list(v, 5);
				}
			}
		}
		return VESC_IF->lbm_enc_sym_nil;
	}
	for (int j = 0; j < 2; j++) {
		const trace_t *t = &d->trace[j];
		if (k < t->count) {
			float sign = j ? -1.f : 1.f;
			const float v[] = {sign * t->pt[k].i, sign * t->pt[k].flux};
			return float_list(v, 2);
		}
		k -= t->count;
	}
	return VESC_IF->lbm_enc_sym_nil;
}

static void stop(void *arg) {
	data *d = arg;
	d->stop = true;
	VESC_IF->request_terminate(d->thread);
	VESC_IF->free(d);
}

INIT_FUN(lib_info *info) {
	INIT_START
	data *d = VESC_IF->malloc(sizeof(data));
	if (!d) {
		return false;
	}
	memset(d, 0, sizeof(data));
	info->stop_fun = stop;
	info->arg = d;
	VESC_IF->lbm_add_extension("ext-cal-start", ext_start);
	VESC_IF->lbm_add_extension("ext-cal-stop", ext_stop);
	VESC_IF->lbm_add_extension("ext-cal-alive", ext_alive);
	VESC_IF->lbm_add_extension("ext-cal-state", ext_state);
	VESC_IF->lbm_add_extension("ext-cal-result", ext_result);
	VESC_IF->lbm_add_extension("ext-cal-point", ext_point);
	d->thread = VESC_IF->spawn(thd, 3072, "Sat Detect", d);
	return true;
}
