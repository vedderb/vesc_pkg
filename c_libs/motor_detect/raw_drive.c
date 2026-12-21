// SPDX-License-Identifier: GPL-3.0-or-later
#include "raw_drive.h"
#include "utils_math.h"

// The supply may move this far from its value at the start of a sequence
#define BUS_SAG .89f
#define BUS_RISE 1.07f

static unsigned raw_code(int c) {
	switch (c) {
	case FOC_RAW_DONE: return CODE_OK;
	case FOC_RAW_STOPPED: return CODE_ABORTED;
	case FOC_RAW_NOT_IDLE: return CODE_NOT_IDLE;
	case FOC_RAW_TIMING: return CODE_TIMING;
	case FOC_RAW_LIMIT: return CODE_LIMIT;
	case FOC_RAW_TIMEOUT: return CODE_TIMEOUT;
	case FOC_RAW_CONFIG: return CODE_CONFIG;
	default: return c >= FOC_RAW_USER ? (unsigned)(c - FOC_RAW_USER) : CODE_FAULT;
	}
}

unsigned rd_prepare(rd_t *rd, float f_zv) {
	if (!VESC_IF->foc_raw_info || !VESC_IF->foc_raw_start || !VESC_IF->foc_raw_set ||
			!VESC_IF->foc_raw_state || !VESC_IF->foc_raw_stop) {
		return CODE_NO_FIRMWARE;
	}
	if (!VESC_IF->foc_raw_info(&rd->info)) {
		return CODE_CONFIG;
	}
	if (!(f_zv > 0.f)) {
		f_zv = 2.f / rd->info.dt;
	}
	if (fabsf((.5f * f_zv) * rd->info.dt - 1.f) > 1e-5f) {
		return CODE_CONFIG;
	}
	rd->bus = VESC_IF->mc_get_input_voltage_filtered();
	// Keep all movement and watchdog durations in milliseconds, to the
	// nearest kHz.
	rd->samples_ms = (uint32_t)(f_zv * .001f + .5f);
	rd->span = rd->info.span;
	return CODE_OK;
}

unsigned rd_guard(rd_t *rd) {
	if (rd->stop || VESC_IF->should_terminate()) {
		return CODE_ABORTED;
	}
	if (VESC_IF->mc_get_fault() != FAULT_CODE_NONE) {
		return CODE_FAULT;
	}
	if (rd->ui_timeout > 0.f && !(VESC_IF->system_time() - rd->ui_seen < rd->ui_timeout)) {
		return CODE_UI;
	}
	VESC_IF->timeout_reset();
	return CODE_OK;
}

void rd_note(rd_t *rd, int why, float a, float b) {
	rd->why = why;
	rd->why_a = a;
	rd->why_b = b;
}

unsigned rd_limited(rd_t *rd, int why, float a, float b) {
	rd_note(rd, why, a, b);
	return CODE_LIMIT;
}

bool rd_bus_ok(const rd_t *rd, float bus) {
	return bus > BUS_SAG * rd->bus && bus < BUS_RISE * rd->bus;
}

int rd_check(rd_t *rd, const foc_raw_sample_t *x, float limit, bool band, float *alpha, float *beta) {
	if (x->tick >= rd->finish) {
		return RD_FAIL(CODE_TIMEOUT);
	}
	float bus = x->bus, v_bus = x->v_bus;
	// The firmware checks each sample before this one, and when it stops
	// the drive these are the last bus and the largest sum of the phase
	// currents that it passed
	rd->why_a = bus;
	if (band && (!rd_bus_ok(rd, bus) || !rd_bus_ok(rd, v_bus))) {
		return RD_FAIL(rd_limited(rd, WHY_BUS, rd_bus_ok(rd, bus) ? v_bus : bus, rd->bus));
	}
	bool safe = limit < rd->abs_max;
	const float *sample = x->currents;
	float norm2 = 0.f;
	*alpha = *beta = 0.f;
	if (sample) {
		*alpha = (2.f * sample[0] - sample[1] - sample[2]) * (1.f / 3.f);
		*beta = (sample[1] - sample[2]) * ONE_BY_SQRT3;
		norm2 = *alpha * *alpha + *beta * *beta;
		if (norm2 > rd->peak2) {
			rd->peak2 = norm2;
		}
		// The largest sum alone cannot tell an offset from rare spikes, as
		// the drive stops at the first sum over the limit
		float sum = fabsf(sample[0] + sample[1] + sample[2]);
		rd->why_b = fmaxf(rd->why_b, sum);
		rd->sum2 += sum * sum;
		rd->sums++;
		safe = safe && norm2 <= limit * limit && fabsf(sample[0]) < limit + 1.f &&
				fabsf(sample[1]) < limit + 1.f && fabsf(sample[2]) < limit + 1.f;
	}
	if (!safe) {
		return RD_FAIL(rd_limited(rd, WHY_CURRENT, sqrtf(norm2), limit));
	}
	return FOC_RAW_RUNNING;
}

bool rd_set(rd_t *rd, float alpha, float beta, float v_bus, int flags) {
	if (VESC_IF->foc_raw_set(alpha, beta, flags)) {
		return true;
	}
	// The firmware limits the voltage to the filtered bus
	rd_limited(rd, WHY_VOLTAGE, sqrtf(alpha * alpha + beta * beta), rd->span * v_bus);
	return false;
}

// The interrupt owns the state of the drive until the drive has ended
bool rd_execute(rd_t *rd, foc_raw_cb_t cb, void *arg, float current, uint32_t finish, bool settle) {
	rd->finish = finish;
	rd->error = rd_guard(rd);
	if (rd->error) {
		return false;
	}
	// The timeout thread of the firmware clears an app timeout only on its
	// next pass after the reset in rd_guard, and the raw drive refuses to
	// start before that. A motor at rest without input has always timed out.
	for (int i = 0; i < 5 && VESC_IF->timeout_has_timeout(); i++) {
		VESC_IF->sleep_ms(10);
	}
	rd->sequences++;
	// The firmware does not say which of its limits stopped the drive. The
	// checks of the callback replace this when one of them stops it.
	rd_limited(rd, WHY_FIRMWARE, VESC_IF->mc_get_input_voltage_filtered(), 0.f);
	rd->why_c = rd->sum2 = 0.f;
	rd->sums = 0;
	int code = VESC_IF->foc_raw_start(cb, arg, current);
	if (code != FOC_RAW_RUNNING) {
		rd->error = raw_code(code);
		if (code == FOC_RAW_NOT_IDLE) {
			rd_note(rd, WHY_START, VESC_IF->mc_get_rpm(), 0.f);
		}
		return false;
	}
	float t0 = VESC_IF->system_time(), most = rd->finish / (float)rd->samples_ms * .001f + .012f;
	for (;;) {
		VESC_IF->sleep_ms(2);
		code = VESC_IF->foc_raw_state();
		if (code != FOC_RAW_RUNNING) {
			rd->error = raw_code(code);
			if (code == FOC_RAW_NOT_IDLE) {
				rd_note(rd, WHY_FIRST, VESC_IF->mc_get_rpm(), 0.f);
			}
			break;
		}
		unsigned error = rd_guard(rd);
		if (!error && VESC_IF->system_time() - t0 > most) {
			error = CODE_TIMEOUT;
		}
		if (error) {
			VESC_IF->foc_raw_stop();
			rd->error = error;
			break;
		}
	}
	rd->why_c = rd->sums ? sqrtf(rd->sum2 / rd->sums) : 0.f;
	// Give the undriven observer time to settle before the next sequence
	if (settle && !rd->error) {
		int stable = 0;
		float rpm = 0.f, fastest = 0.f;
		for (int i = 0; i < 75 && !rd->error; i++) {
			VESC_IF->sleep_ms(10);
			rd->error = rd_guard(rd);
			rpm = VESC_IF->mc_get_rpm();
			fastest = fmaxf(fastest, fabsf(rpm));
			stable = fabsf(rpm) < 10.f ? stable + 1 : 0;
			if (i >= 15 && stable >= 3) {
				break;
			}
		}
		if (!rd->error && stable < 3) {
			rd->error = CODE_NOT_IDLE;
			rd_note(rd, WHY_SETTLE, rpm, fastest);
		}
	}
	return !rd->error;
}
