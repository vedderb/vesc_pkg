// SPDX-License-Identifier: GPL-3.0-or-later
// Sampled Data of VESC Tool (COMM_SAMPLE_PRINT), which the firmware leaves to this package so that the
// buffer of the samples takes lisp memory only when the package is installed and sampling.
#include "vesc_c_if.h"
#include <string.h>

HEADER

#define COMM_SAMPLE_PRINT	19
// VESC Tool waits for this many samples in the trigger modes
#define LEN_MAX				1000

// debug_sampling_mode of the firmware
enum {
	MODE_OFF,
	MODE_NOW,
	MODE_START,
	MODE_TRIGGER_START,
	MODE_TRIGGER_FAULT,
	MODE_TRIGGER_START_NOSEND,
	MODE_TRIGGER_FAULT_NOSEND,
	MODE_SEND_LAST,
	MODE_SEND_SINGLE
};

typedef void (*reply_t)(unsigned char *data, unsigned int len);

// Half floats, as the ADC has 12 bits, so that 1000 samples take 16 kB
typedef struct {
	__fp16 curr[3];
	__fp16 v[3];
	__fp16 curr_tot;
	uint8_t phase; // In 250 steps of a turn
} sample_t;

typedef struct {
	// Held while the buffer and the capture change, as the handler of COMM_SAMPLE_PRINT and the
	// thread both send samples
	lib_mutex lock;
	lib_semaphore wake;
	lib_thread thread;

	sample_t *buf;
	int buf_len;
	int mode, len, decim, motor;
	bool raw;
	float f_samp;
	reply_t reply;

	// The trigger modes keep a ring of LEN_MAX samples, len of them before the trigger
	bool ring, active;
	volatile bool done;
	int now, decim_cnt, trigger, end;

	// What the last capture sends: count samples from offset in buf
	int count, offset;
	bool send;
	reply_t send_reply;
} data;

static void finish(data *d) {
	d->offset = d->ring ? d->end : 0;
	d->count = d->ring ? LEN_MAX : d->len;
	d->done = true;
}

static void pwm_cb(void) {
	data *d = (data*)ARG;

	// On hardware with two motors this runs for both
	if (d->done || (VESC_IF->mc_isr_motor() == 2) != (d->motor == 2) || ++d->decim_cnt < d->decim) {
		return;
	}
	d->decim_cnt = 0;

	sample_t *s = &d->buf[d->now];
	float curr[3], v[3];
	VESC_IF->mc_get_phase_currents(curr, d->raw);
	VESC_IF->mc_get_phase_voltages(v);
	for (int i = 0;i < 3;i++) {
		s->curr[i] = curr[i];
		s->v[i] = v[i];
	}
	s->curr_tot = VESC_IF->mc_get_tot_current();
	s->phase = VESC_IF->foc_get_phase() * (250.0 / 360.0);
	const bool running = VESC_IF->mc_get_state() == MC_STATE_RUNNING;

	if (!d->ring) {
		if (d->now == 0 && d->mode == MODE_START && !running) {
			return;
		}
		if (++d->now == d->len) {
			finish(d);
		}
		return;
	}

	if (d->trigger < 0) {
		const bool on_start = d->mode == MODE_TRIGGER_START || d->mode == MODE_TRIGGER_START_NOSEND;
		if (on_start ? running : VESC_IF->mc_get_fault() != FAULT_CODE_NONE) {
			d->trigger = d->now;
			d->end = (d->now - d->len + LEN_MAX) % LEN_MAX;
		}
	}
	if (++d->now == LEN_MAX) {
		d->now = 0;
	}
	if (d->trigger >= 0 && d->now == d->end) {
		finish(d);
	}
}

static void append_u32(uint8_t *b, int *ind, uint32_t v) {
	b[(*ind)++] = v >> 24;
	b[(*ind)++] = v >> 16;
	b[(*ind)++] = v >> 8;
	b[(*ind)++] = v;
}

// float32_auto of the firmware is the IEEE 754 word for all but subnormal numbers
static void append_float(uint8_t *b, int *ind, float f) {
	union { float f; uint32_t u; } v = {f};
	append_u32(b, ind, v.u);
}

// False when the last capture has no sample ind
static bool send_sample(data *d, int ind, reply_t reply) {
	VESC_IF->mutex_lock(d->lock);
	const bool valid = ind >= 0 && ind < d->count;
	sample_t s = {0};
	if (valid) {
		s = d->buf[(ind + d->offset) % d->buf_len];
	}
	const float f_samp = d->f_samp;
	VESC_IF->mutex_unlock(d->lock);

	if (!valid || !reply) {
		return false;
	}

	// VESC Tool shows the phase voltages from their mean
	const float v_zero = ((float)s.v[0] + (float)s.v[1] + (float)s.v[2]) / 3.0;

	uint8_t b[50];
	int i = 0;
	b[i++] = COMM_SAMPLE_PRINT;
	b[i++] = ind >> 8;
	b[i++] = ind;
	for (int j = 0;j < 3;j++) {
		append_float(b, &i, s.curr[j]);
	}
	for (int j = 0;j < 3;j++) {
		append_float(b, &i, s.v[j] - v_zero);
	}
	append_float(b, &i, v_zero);
	append_float(b, &i, s.curr_tot);
	append_float(b, &i, f_samp);
	b[i++] = 0; // Status
	b[i++] = s.phase;
	append_u32(b, &i, ind);
	reply(b, i);
	return true;
}

static void start(data *d, int mode, int len, int decim, bool raw, reply_t reply) {
	VESC_IF->mutex_lock(d->lock);
	VESC_IF->mc_set_pwm_callback(0);
	d->active = false;
	d->count = 0;
	if (d->buf) {
		VESC_IF->free(d->buf);
		d->buf = 0;
	}

	// In the trigger modes len is the number of samples before the trigger
	const bool ring = mode >= MODE_TRIGGER_START;
	if (mode >= MODE_NOW && mode <= MODE_TRIGGER_FAULT_NOSEND && (ring || len > 0)) {
		d->ring = ring;
		d->buf_len = d->ring ? LEN_MAX : len;
		d->buf = VESC_IF->malloc(d->buf_len * sizeof(sample_t));
		if (d->buf) {
			// Samples before the trigger that the ring did not reach read 0
			memset(d->buf, 0, d->buf_len * sizeof(sample_t));
			d->mode = mode;
			d->len = len;
			d->decim = decim > 0 ? decim : 1;
			d->f_samp = VESC_IF->mc_get_sampling_frequency_now() / d->decim;
			d->raw = raw;
			d->reply = reply;
			d->motor = VESC_IF->mc_motor_now();
			d->now = 0;
			d->decim_cnt = 0;
			d->trigger = -1;
			d->done = false;
			d->active = true;
			VESC_IF->mc_set_pwm_callback(pwm_cb);
		} else {
			VESC_IF->printf("Sampled Data: no memory for %d samples", d->buf_len);
		}
	}
	VESC_IF->mutex_unlock(d->lock);
}

static void command(unsigned char *pkt, unsigned int len, reply_t reply) {
	data *d = (data*)ARG;
	if (len < 5 || pkt[0] != COMM_SAMPLE_PRINT) {
		return;
	}
	pkt++;
	len--;

	const int mode = pkt[0];
	int n = pkt[1] << 8 | pkt[2];
	if (n > LEN_MAX) {
		n = LEN_MAX;
	}

	switch (mode) {
	case MODE_SEND_LAST:
		VESC_IF->mutex_lock(d->lock);
		d->send = true;
		d->send_reply = reply;
		VESC_IF->mutex_unlock(d->lock);
		VESC_IF->sem_signal(d->wake);
		break;

	// VESC Tool asks for all samples that it is missing at once
	case MODE_SEND_SINGLE:
		send_sample(d, n, reply);
		break;

	default:
		start(d, mode, n, pkt[3], len > 4 && pkt[4], reply);
		break;
	}
}

// Sends the samples of a capture that ended, and of MODE_SEND_LAST, outside of the handler as that
// takes a while
static void thd(void *arg) {
	data *d = (data*)arg;

	while (!VESC_IF->should_terminate()) {
		VESC_IF->sem_wait_to(d->wake, SYSTEM_TICK_RATE_HZ / 100);

		VESC_IF->mutex_lock(d->lock);
		if (d->active && d->done) {
			VESC_IF->mc_set_pwm_callback(0);
			d->active = false;
			if (d->mode != MODE_TRIGGER_START_NOSEND && d->mode != MODE_TRIGGER_FAULT_NOSEND) {
				d->send = true;
				d->send_reply = d->reply;
			}
		}
		const bool send = d->send;
		const reply_t reply = d->send_reply;
		d->send = false;
		VESC_IF->mutex_unlock(d->lock);

		// A slow link takes seconds, and the stop of the lib waits for this thread
		for (int i = 0;send && !VESC_IF->should_terminate() && send_sample(d, i, reply);i++) {}
	}
}

static void stop(void *arg) {
	data *d = (data*)arg;
	VESC_IF->set_command_handler(0);
	VESC_IF->mc_set_pwm_callback(0);
	VESC_IF->request_terminate(d->thread);
	VESC_IF->free(d->buf);
	VESC_IF->free(d->lock);
	VESC_IF->free(d->wake);
	VESC_IF->free(d);
}

INIT_FUN(lib_info *info) {
	INIT_START

	if (!VESC_IF->set_command_handler) {
		VESC_IF->printf("Sampled Data: the firmware takes the samples itself");
		return false;
	}

	data *d = VESC_IF->malloc(sizeof(data));
	if (!d) {
		return false;
	}
	*d = (data){0};
	d->lock = VESC_IF->mutex_create();
	d->wake = VESC_IF->sem_create();

	info->stop_fun = stop;
	info->arg = d;

	d->thread = VESC_IF->spawn(thd, 1024, "Sampled Data", d);
	VESC_IF->set_command_handler(command);

	return true;
}
