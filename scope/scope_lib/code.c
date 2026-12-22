// SPDX-License-Identifier: GPL-3.0-or-later
// Oscilloscope of the phase currents and voltages, of the input voltage, of ADC 1 to 3 and of the sin/cos encoder. The samples are taken in
// the PWM callback and sent to the UI of the package as custom app data, one frame for each request, so that the UI
// sets the pace.
#include "vesc_c_if.h"

HEADER

#define LEN_MAX		1000
// Leaves room for the framing of CAN forwarding and BLE
#define PKT_MAX		400
// Ia, Ib, Ic, Va, Vb, Vc, Vin, ADC 1, ADC 2, ADC 3, sin and cos, in groups with a scale each: the currents, the
// voltages and the ADC
#define CH_NUM		12
#define GRP_NUM		3
#define CH_ADC		7
// The trigger sources that are not channels
#define SRC_POS		CH_NUM
#define SRC_FAULT	(CH_NUM + 1)
// The packets start with this byte and their type
#define MAGIC		'O'

enum { MODE_AUTO, MODE_NORMAL, MODE_FREE };
enum { ST_IDLE, ST_ARMED, ST_DONE };

typedef struct {
	// Held while the request and the buffer change, as the handler of the app data and the thread both use them
	lib_mutex lock;
	lib_semaphore wake;
	lib_thread thread;
	// Half floats of the channels in the mask, as the ADC has 12 bits
	__fp16 *buf;
	int buf_len;

	int seq, n, pre, decim, mode, motor, mask, nch;
	uint8_t chs[CH_NUM];
	bool neutral, raw;
	int src;
	bool falling;
	float level, hyst, f_samp, timeout, armed_at, wait_sent, active_at;
	float scale[GRP_NUM];

	// The capture of the PWM callback. Post is the number of samples still to take from the trigger, and
	// negative before it.
	volatile int state;
	volatile bool force;
	volatile int post;
	int now, filled, decim_cnt, start;
	float x_last, frac;
	bool low, triggered;

	uint8_t pkt[PKT_MAX];
} data;

static int grp(int c) {
	return c < 3 ? 0 : c < CH_ADC ? 1 : 2;
}

static void pwm_cb(void) {
	data *d = (data*)ARG;

	// On hardware with two motors this runs for both
	if (d->state != ST_ARMED || (VESC_IF->mc_isr_motor() == 2) != (d->motor == 2) || ++d->decim_cnt < d->decim) {
		return;
	}
	d->decim_cnt = 0;

	float v[CH_NUM];
	VESC_IF->mc_get_phase_currents(v, d->raw);
	VESC_IF->mc_get_phase_voltages(v + 3);
	if (d->neutral) {
		// A division takes 14 cycles
		const float mean = (v[3] + v[4] + v[5]) * (1.0 / 3.0);
		for (int i = 3;i < 6;i++) {
			v[i] -= mean;
		}
	}
	// The input voltage and the ADC are read for the channels shown and for the trigger, as each read is a call into
	// the firmware. Written out, as at -Os a loop over them adds half the time of the call to each.
	const int reads = d->mask | 1 << d->src;
	if (reads & (1 << 6)) {
		v[6] = VESC_IF->mc_get_input_voltage();
	}
	if (reads & (1 << 7)) {
		v[7] = VESC_IF->io_read_analog(VESC_PIN_ADC1);
	}
	if (reads & (1 << 8)) {
		v[8] = VESC_IF->io_read_analog(VESC_PIN_ADC2);
	}
	if (reads & (1 << 9)) {
		v[9] = VESC_IF->io_read_analog(VESC_PIN_ADC3);
	}
	if (reads & (1 << 10)) {
		v[10] = VESC_IF->io_read_analog(VESC_PIN_ENC_SIN);
	}
	if (reads & (1 << 11)) {
		v[11] = VESC_IF->io_read_analog(VESC_PIN_ENC_COS);
	}

	// Tested at the end, as -Os tests a for loop at the start and branches back, which doubles its cost
	__fp16 *s = d->buf + d->now * d->nch;
	const uint8_t *ch = d->chs, *end = d->chs + d->nch;
	do {
		*s++ = v[*ch++];
	} while (ch < end);

	// How far past the level, so positive after the edge. The position is from the trigger angle, -180 to 180
	// degrees, and a fault steps from -1 to 1.
	float x;
	if (d->src == SRC_POS) {
		x = VESC_IF->foc_get_phase() - d->level;
		if (x >= 180.0) {
			x -= 360.0;
		} else if (x < -180.0) {
			x += 360.0;
		}
	} else if (d->src == SRC_FAULT) {
		x = VESC_IF->mc_get_fault() == FAULT_CODE_NONE ? -1.0 : 1.0;
	} else {
		x = v[d->src] - d->level;
	}
	if (d->falling) {
		x = -x;
	}

	// The edge from below the hysteresis to the level. A step of half a turn or more is the wrap of the position
	// on the other side.
	bool cross = false;
	if (x < -d->hyst) {
		d->low = true;
	} else if (x >= 0.0) {
		cross = d->low && (d->src != SRC_POS || x - d->x_last < 180.0);
		d->low = false;
	}

	if (d->post < 0 && d->filled >= d->pre && (cross || d->force || d->mode == MODE_FREE)) {
		d->triggered = cross;
		// The part of the sample period from the crossing to this sample
		d->frac = cross ? x / (x - d->x_last) : 0.0;
		d->post = d->n - d->pre;
	}
	d->x_last = x;

	if (++d->now == d->n) {
		d->now = 0;
	}
	if (d->filled < d->n) {
		d->filled++;
	}
	if (d->post > 0 && --d->post == 0) {
		d->start = d->now;
		d->state = ST_DONE;
	}
}

static void put_u16(uint8_t *b, int *i, int v) {
	b[(*i)++] = v >> 8;
	b[(*i)++] = v;
}

// As the float32 of DataView in the UI
static void put_f32(uint8_t *b, int *i, float f) {
	union { float f; uint32_t u; } v = {f};
	put_u16(b, i, v.u >> 16);
	put_u16(b, i, v.u);
}

static int get_u16(const uint8_t *b) {
	return b[0] << 8 | b[1];
}

static float get_f32(const uint8_t *b) {
	union { uint32_t u; float f; } v = {(uint32_t)b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]};
	return v.f;
}

// Request: seq, samples, span in seconds, mode, trigger level, pre-trigger percent, channel mask, options, trigger
// source and the hysteresis of the level. The level is the angle for the position. The hysteresis keeps the noise
// around the level from triggering. The options are voltages from neutral, raw currents and the falling edge, or
// backwards for the position. The span sets the decimation, and with it the number of
// samples up to the requested.
static void arm(data *d, const uint8_t *b) {
	const int mask = get_u16(b + 14) & ((1 << CH_NUM) - 1);
	if (!mask) {
		return;
	}
	int nch = 0;
	for (int c = 0;c < CH_NUM;c++) {
		nch += (mask >> c) & 1;
	}

	const float full = get_f32(b + 4) * VESC_IF->mc_get_sampling_frequency_now();
	int n = get_u16(b + 2);
	n = n < 10 ? 10 : n > LEN_MAX ? LEN_MAX : n;
	const int decim = full > n ? (int)((full - 1.0) / n) + 1 : 1;
	n = (int)(full / decim + 0.5) < n ? (int)(full / decim + 0.5) : n;
	n = n < 10 ? 10 : n;
	const int pre = n * b[13] / 100;

	VESC_IF->mutex_lock(d->lock);
	VESC_IF->mc_set_pwm_callback(0);
	d->state = ST_IDLE;
	if (d->buf_len < n * nch) {
		VESC_IF->free(d->buf);
		d->buf = VESC_IF->malloc(n * nch * sizeof(__fp16));
		d->buf_len = d->buf ? n * nch : 0;
	}

	if (d->buf) {
		d->seq = get_u16(b);
		d->n = n;
		d->pre = pre < n ? pre : n - 1;
		d->decim = decim;
		d->mode = b[8];
		d->level = get_f32(b + 9);
		d->src = b[17] <= SRC_FAULT ? b[17] : SRC_POS;
		d->falling = b[16] & 4;
		d->hyst = get_f32(b + 18);
		d->low = false;
		d->mask = mask;
		d->nch = 0;
		for (int c = 0;c < CH_NUM;c++) {
			if (mask & (1 << c)) {
				d->chs[d->nch++] = c;
			}
		}
		d->neutral = b[16] & 1;
		d->raw = b[16] & 2;
		d->motor = VESC_IF->mc_motor_now();
		d->f_samp = VESC_IF->mc_get_sampling_frequency_now() / decim;
		d->timeout = 2.0 * n / d->f_samp + 0.1;
		d->armed_at = VESC_IF->system_time();
		d->active_at = d->armed_at;
		d->wait_sent = d->armed_at;
		d->now = 0;
		d->filled = 0;
		d->decim_cnt = 0;
		d->force = false;
		d->post = -1;
		d->state = ST_ARMED;
		VESC_IF->mc_set_pwm_callback(pwm_cb);
	} else {
		VESC_IF->printf("Oscilloscope: no memory for %d samples of %d channels", n, nch);
	}
	VESC_IF->mutex_unlock(d->lock);
}

static void disarm(data *d) {
	VESC_IF->mutex_lock(d->lock);
	VESC_IF->mc_set_pwm_callback(0);
	d->state = ST_IDLE;
	VESC_IF->free(d->buf);
	d->buf = 0;
	d->buf_len = 0;
	VESC_IF->mutex_unlock(d->lock);
}

// Each group is scaled to the int16 range by its peak
static int put_header(data *d) {
	float peak[GRP_NUM] = {0.0, 0.0, 0.0};
	for (int i = 0;i < d->n * d->nch;i++) {
		const float v = d->buf[i];
		const float a = v < 0.0 ? -v : v;
		const int g = grp(d->chs[i % d->nch]);
		if (a > peak[g]) {
			peak[g] = a;
		}
	}
	for (int g = 0;g < GRP_NUM;g++) {
		d->scale[g] = peak[g] > 0.0 ? peak[g] / 32767.0 : 1.0;
	}

	VESC_IF->mc_select_motor_thread(d->motor);
	uint8_t *b = d->pkt;
	int i = 0;
	b[i++] = MAGIC;
	b[i++] = 'H';
	put_u16(b, &i, d->seq);
	put_u16(b, &i, d->n);
	put_u16(b, &i, d->pre);
	put_u16(b, &i, d->mask);
	b[i++] = d->triggered | d->raw << 1;
	put_f32(b, &i, d->f_samp);
	put_f32(b, &i, d->frac);
	for (int g = 0;g < GRP_NUM;g++) {
		put_f32(b, &i, d->scale[g]);
	}
	put_f32(b, &i, VESC_IF->mc_get_rpm());
	return i;
}

// The samples from first that fit in a packet
static int put_chunk(data *d, int *first) {
	const int fit = (PKT_MAX - 6) / (2 * d->nch);
	const int cnt = d->n - *first < fit ? d->n - *first : fit;

	uint8_t *b = d->pkt;
	int i = 0;
	b[i++] = MAGIC;
	b[i++] = 'D';
	put_u16(b, &i, d->seq);
	put_u16(b, &i, *first);
	for (int k = 0;k < cnt;k++) {
		const __fp16 *s = d->buf + (d->start + *first + k) % d->n * d->nch;
		for (int j = 0;j < d->nch;j++) {
			const float q = s[j] / d->scale[grp(d->chs[j])];
			put_u16(b, &i, (int)(q + (q < 0.0 ? -0.5 : 0.5)));
		}
	}
	*first += cnt;
	return i;
}

static void app_data(unsigned char *b, unsigned int len) {
	data *d = (data*)ARG;
	if (len >= 24 && b[0] == MAGIC && b[1] == 'R') {
		arm(d, b + 2);
	} else if (len >= 2 && b[0] == MAGIC && b[1] == 'S') {
		disarm(d);
	}
}

static void thd(void *arg) {
	data *d = (data*)arg;

	while (!VESC_IF->should_terminate()) {
		VESC_IF->sem_wait_to(d->wake, SYSTEM_TICK_RATE_HZ / 100);
		const float now = VESC_IF->system_time();

		VESC_IF->mutex_lock(d->lock);
		const int seq = d->seq;
		int len = 0;
		bool frame = false;
		if (d->state == ST_DONE) {
			VESC_IF->mc_set_pwm_callback(0);
			d->state = ST_IDLE;
			len = put_header(d);
			frame = true;
		} else if (d->state == ST_ARMED && d->post < 0) {
			if (d->mode == MODE_AUTO && now - d->armed_at > d->timeout) {
				d->force = true;
			}
			// Tells the UI that the request arrived and waits for the trigger
			if (now - d->wait_sent > 0.25) {
				d->wait_sent = now;
				d->pkt[len++] = MAGIC;
				d->pkt[len++] = 'W';
				put_u16(d->pkt, &len, seq);
			}
		} else if (d->state == ST_IDLE && d->buf && now - d->active_at > 5.0) {
			// The UI is gone, as it asks for the next frame when it has this one
			VESC_IF->free(d->buf);
			d->buf = 0;
			d->buf_len = 0;
		}
		VESC_IF->mutex_unlock(d->lock);

		if (len) {
			VESC_IF->send_app_data(d->pkt, len);
		}

		for (int first = 0;frame && !VESC_IF->should_terminate();) {
			VESC_IF->mutex_lock(d->lock);
			// A new request replaces the frame
			frame = d->seq == seq && d->state == ST_IDLE && d->buf && first < d->n;
			len = frame ? put_chunk(d, &first) : 0;
			d->active_at = VESC_IF->system_time();
			VESC_IF->mutex_unlock(d->lock);
			if (frame) {
				VESC_IF->send_app_data(d->pkt, len);
			}
		}
	}
}

static void stop(void *arg) {
	data *d = (data*)arg;
	VESC_IF->set_app_data_handler(0);
	VESC_IF->mc_set_pwm_callback(0);
	VESC_IF->request_terminate(d->thread);
	VESC_IF->free(d->buf);
	VESC_IF->free(d->lock);
	VESC_IF->free(d->wake);
	VESC_IF->free(d);
}

INIT_FUN(lib_info *info) {
	INIT_START

	if (!VESC_IF->mc_get_input_voltage) {
		VESC_IF->printf("Oscilloscope: the firmware is too old");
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

	d->thread = VESC_IF->spawn(thd, 1024, "Oscilloscope", d);
	VESC_IF->set_app_data_handler(app_data);

	return true;
}
