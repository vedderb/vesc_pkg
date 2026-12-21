// SPDX-License-Identifier: GPL-3.0-or-later
// Measurements on the raw drive of the firmware. A thread runs each sequence
// of a measurement with rd_execute, and a callback in the ADC interrupt sets
// the voltage of each half period. The firmware keeps the protection of the
// bridge. The checks here keep the currents within what the measurement
// needs, and stop it when the user, a fault or the UI does.
#ifndef RAW_DRIVE_H_
#define RAW_DRIVE_H_

#include "vesc_c_if.h"

// Result codes. 0 and 1 are those of hfi_calibrate, which also uses 2 to 6.
enum {
	CODE_OK = 0,
	CODE_ABORTED = 1, // Stopped
	CODE_CONFIG = 7, // The motor configuration does not allow the measurement
	CODE_NOT_IDLE,
	CODE_TIMING,
	CODE_LIMIT,
	CODE_FAULT,
	CODE_TIMEOUT,
	CODE_NO_FIRMWARE, // The firmware has no raw drive
	CODE_UI // The UI stopped answering
};
// The check that ended a measurement with CODE_LIMIT or CODE_NOT_IDLE, as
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

// The code that a callback ends the drive with for a result code
#define RD_FAIL(code) (FOC_RAW_USER + (code))

typedef struct {
	// From rd_prepare
	foc_raw_info_t info;
	float bus, span;
	uint32_t samples_ms; // V0 and V7 samples in a millisecond
	// Set by the measurement. The UI keeps it alive by setting ui_seen to the
	// system time, which ui_timeout 0 leaves out.
	float abs_max, ui_timeout;
	volatile float ui_seen;
	volatile bool stop;
	uint32_t finish; // Ticks after which the sequence stops
	int sequences;
	unsigned error;
	// The check that ended the last sequence, see WHY_
	int why;
	float why_a, why_b, why_c;
	// The largest current vector squared, and the squares of the sums of the phase currents
	float peak2, sum2;
	uint32_t sums;
} rd_t;

// The raw drive of the motor of the calling thread and the input voltage. f_zv
// is the frequency of the V0 and V7 samples, which 0 takes from the drive.
unsigned rd_prepare(rd_t *rd, float f_zv);
// CODE_OK while the measurement may go on. It is the input of the motor, so
// this resets the app timeout.
unsigned rd_guard(rd_t *rd);
void rd_note(rd_t *rd, int why, float a, float b);
unsigned rd_limited(rd_t *rd, int why, float a, float b);
bool rd_bus_ok(const rd_t *rd, float bus);
// From the callback, first at each sample: the time of the sequence, with band
// the input voltage, and the phase currents up to limit, which it gives as
// alpha and beta, 0 at a sample without them. FOC_RAW_RUNNING, or the code to
// end the drive with.
int rd_check(rd_t *rd, const foc_raw_sample_t *x, float limit, bool band, float *alpha, float *beta);
// From the callback: the voltage of the next half period. False when the
// firmware does not take it, and the drive has ended.
bool rd_set(rd_t *rd, float alpha, float beta, float v_bus, int flags);
// From the thread: one sequence of cb, at most finish ticks long and with
// settle followed by a wait for the rotor to come to rest. False with
// rd->error set when it did not end well.
bool rd_execute(rd_t *rd, foc_raw_cb_t cb, void *arg, float current, uint32_t finish, bool settle);

#endif
