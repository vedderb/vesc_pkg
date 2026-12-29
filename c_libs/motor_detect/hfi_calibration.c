// SPDX-License-Identifier: GPL-3.0-or-later
#include "hfi_calibration.h"
#include <stddef.h>
#include "utils_math.h"
#include "hfi_math.h"

// Sweeps averaged in each scan of the commissioning.
#define CAL_SWEEPS 24
// The rotor is pulled to this angle from the line of the first scan,
// far from the dead point on either pole.
#define CAL_TURN 1.05f
// The current that pulls it rises and falls in CAL_RAMP seconds, and
// stays until the estimator has seen the rotor within CAL_QUIET for
// CAL_WAIT seconds, CAL_HOLD seconds at the most. Without the current a
// detent can take the rotor elsewhere. The estimator of a motor with
// CAL_STRONG saliency follows it there until it is as quiet again,
// CAL_SETTLE seconds at the most. With less saliency the estimator
// follows the current more than the rotor, and would see a rotor that is
// stuck come and go.
#define CAL_ALIGN_CURRENT .30f
#define CAL_RAMP .12f
// Above this part of the current where the reluctance outweighs the magnets, the rotor would come to rest
// beside the current.
#define CAL_ALIGN_FLUX .7f
#define CAL_HOLD 1.f
#define CAL_SETTLE .5f
#define CAL_QUIET .05f
#define CAL_WAIT .1f
// A free rotor swings about the current. The current turns against
// that by CAL_LEAD times what the rotor is ahead of its angle
// CAL_AGO seconds ago, CAL_BAND at the most.
#define CAL_AGO .005f
#define CAL_LEAD 6.f
#define CAL_BAND .5f
// The second scan must find the rotor this near to where it was pulled,
// after this many tries at the most.
#define CAL_ALIGNED .40f
#define CAL_TRIES 3
// Friction or reluctance holds a rotor no further than this behind the
// current. A line of largest response further away is not at the pole.
#define CAL_BEHIND 1.2f
// The q current reverses between either sign of each point of the
// profile while the response is measured. A period counts where the
// current moved by less than this part of a step.
#define CAL_NEAR .4f
// Periods at a point that give the rotor the momentum of a half wave,
// the half waves after which the rotor comes to rest, and the periods
// without q current at the start.
#define CAL_STAY 6
#define CAL_WAVES 3
#define CAL_IDLE (4 * CAL_STAY)
// With negative d current, the parts that a point can take, how near to
// its own the d current has to be, in steps, and the periods it has to
// get there.
#define CAL_PARTS 40
#define CAL_NEAR_D .5f
#define CAL_RISE 400
// Steps that a wave adds to its point when the current gets there.
#define CAL_GROWN 8.f
// The most periods that it may take.
#define CAL_PERIODS_MAX 12000
// Periods for the current to fall at the end.
#define CAL_REST 12
// The response under load varies with the slots that the rotor faces.
// Measure with the rotor at up to this many angles, CAL_PLACE apart. Five
// angles a fifth of a turn apart cancel the harmonics up to the fourth and
// the sixth and twelfth, of which slots give the sixth and twelfth, and
// what is fixed to the stator, as unequal phase shunts, the second. The
// step is large enough that a rotor that did not follow shows, and the
// angles so far then have to do.
#define CAL_PLACES 5
#define CAL_PLACE 1.2566f
// The carrier volts of a hold are averaged over this many seconds.
#define CAL_STIFF .03f
// The angles of the holds fit the slots with a cosine part below this share
// of the sine part.
#define CAL_SLOT_SINE .3f
// A later scan may be this far from where the rotor was pulled to.
#define CAL_PLACE_NEAR .87f
// A larger reference current than the iron needs to show its pole makes the start loud. Each one tried is this part
// of the one before, with this many scans at each angle of the rotor.
#define CAL_QUIETER .7f
#define CAL_LEVELS 8
#define CAL_REPEAT 3
// The quietest one that works takes all of the voltage that a scan goes up to. Three above it the first try of a scan
// has that voltage, and one more is the margin for hot magnets and a rotor that rolls.
#define CAL_SPARE 4
// Cosine of the angle that a start-up scan may be off the pole, from where the carrier pulls the estimate in
#define CAL_FOUND .7f
// Sum of squared flux steps that a point needs.
#define CAL_MIN_STEPS 400.f
// Saliency under load that needs no more d current, and the least
// saliency at rest that can be calibrated.
#define CAL_STRONG .3f
// With less saliency at rest the d current has to make it.
#define CAL_WEAKEST .004f
// A motor that keeps less saliency than this along its profile is tried
// with a least d current as well, which is there without load.
#define CAL_ENOUGH .08f
// Half of the d current does when it keeps this much of the saliency, and
// this much at least.
#define CAL_KEEP .667f
#define CAL_KEEP_LEAST .12f
// Where the torque of the reluctance is this much of that of the magnets,
// negative d current takes less current for the same torque.
#define CAL_RELUCTANCE 1.5f
#define CAL_RELUCTANCE_BIAS -1.25f

typedef struct {
	hfi_vec_t p, q, r; // Sums of d r, d conj(r) and r^2 over the flux steps r
	float w; // Sum of |r|^2
	float at; // The same sum times the current, in steps of the profile
} cal_bin_t;

// What the measurements give for each point of the profile: G2 / G0 as
// seen from the pole, with the response across it taken as odd in the q
// current, and the current that was reached.
typedef struct {
	hfi_vec_t turn[HFI_SAT_POINTS];
	float at[HFI_SAT_POINTS];
	int count;
} cal_turn_t;

// The response at each point of the profile, for either sign of q current.
typedef struct {
	float step, bias;
	float least; // d current that stays without q current
	cal_bin_t idle; // The response without q current
	float volts, carrier;
	float moved, top; // Momentum that the rotor has from this point, and gets each way
	float had; // Steps that the point had when it began
	float was; // The q current a period ago
	hfi_vec_t from; // Takes twice the angle of the pole out of the response
	int level, way, waves, rest;
	bool closing, done;
	cal_bin_t bin[2][HFI_SAT_POINTS];
} cal_load_t;

static hfi_drive_t scan_step(hfi_fixture_t *d, void *pattern, int k) {
	(void)pattern;
	(void)k;
	return (hfi_drive_t){.mode = d->state->status == HFI_ACQUIRING ? HFI_PROBE : HFI_END};
}

static bool scan(hfi_fixture_t *d) {
	hfi_sat_t *s = d->state;
	// Every scan finds the rotor the way the first one did.
	int8_t prefer = d->prefer;
	hfi_sat_init(s, d->cfg, (hfi_cal_t){0});
	s->prefer = prefer;
	s->raw = true;
	s->share = 1.f;
	s->sweeps = CAL_SWEEPS;
	return d->execute(d, scan_step, NULL) && s->status == HFI_TRACKING;
}

// Start-up scans with less and less reference current
typedef struct {
	hfi_settings_t cfg;
	int count;
	float angle[CAL_LEVELS * CAL_REPEAT];
} cal_quiet_t;

static hfi_drive_t quiet_step(hfi_fixture_t *d, void *pattern, int k) {
	cal_quiet_t *o = pattern;
	hfi_sat_t *s = d->state;
	bool found = k && s->status == HFI_TRACKING;
	if (found) {
		o->angle[o->count++] = s->angle;
	}
	if (found || !k) {
		if (o->count % CAL_REPEAT == 0) {
			o->cfg.current *= CAL_QUIETER;
			hfi_sat_defaults(&o->cfg, d->bus);
		}
		hfi_sat_init(s, &o->cfg, (hfi_cal_t){0});
	}
	bool end = o->count == CAL_LEVELS * CAL_REPEAT || o->cfg.current < d->least || k >= CAL_PERIODS_MAX;
	return (hfi_drive_t){.mode = end ? HFI_END : HFI_PROBE};
}

static bool quiet_scans(hfi_fixture_t *d, cal_quiet_t *o) {
	const hfi_settings_t *cfg = d->cfg;
	*o = (cal_quiet_t){.cfg = *cfg};
	if (CAL_QUIETER * cfg->current < d->least) {
		return true;
	}
	d->cfg = &o->cfg;
	bool done = d->execute(d, quiet_step, o);
	d->cfg = cfg;
	return done;
}

// Levels at which all scans have found the pole, if a pulse toward it draws more [0] or less [1] current
static void quiet_add(const cal_quiet_t *o, float pole, int levels[2]) {
	for (int i = 0; i < 2; i++) {
		int n = 0;
		while (n < o->count && (i ? -1.f : 1.f) * cosf(o->angle[n] - pole) > CAL_FOUND) {
			n++;
		}
		if (n / CAL_REPEAT < levels[i]) {
			levels[i] = n / CAL_REPEAT;
		}
	}
}

// Hold the angle of the estimator and turn the carrier through all
// directions instead.
static void turn_carrier(hfi_sat_t *s) {
	s->open = true;
	s->level = s->volts / s->amps_inv;
	s->wave = (hfi_vec_t){1.f, 0.f};
	s->skip = 3;
}

// How far a line is from an angle, and whether by its other end.
static float fold(float off, bool *flip) {
	utils_norm_angle_rad_call(&off);
	*flip = fabsf(off) > .5f * (float)M_PI;
	if (*flip) {
		off += off > 0.f ? -(float)M_PI : (float)M_PI;
	}
	return off;
}

// What the end of a hold tells of the slots of the stator.
typedef struct {
	float lag; // The estimator's rotor past the current, times the saliency
	float stiff; // Carrier volts for the ripple that they give
} cal_hold_t;

// A pull of the rotor to an angle.
typedef struct {
	float to, slow, mark;
	float held; // Where the estimator had the rotor under the current
	float slid; // How far the rotor went on without it
	cal_hold_t hold;
	bool blind; // The estimator does not see this rotor swing
	int periods, still, fall;
} cal_pull_t;

// Whether the rotor has stayed within CAL_QUIET for CAL_WAIT seconds.
static bool quiet(cal_pull_t *o, float dt) {
	float moved = o->slow - o->mark;
	utils_norm_angle_rad_call(&moved);
	if (fabsf(moved) > CAL_QUIET) {
		o->mark = o->slow;
		o->still = 0;
	}
	return ++o->still * dt > CAL_WAIT;
}

// Scan, then hold a current at the angle while the estimator follows the
// rotor. The current stays where it is whatever the estimator finds: its
// angle only turns the current against the swing of the rotor.
static hfi_drive_t pull_step(hfi_fixture_t *d, void *pattern, int k) {
	(void)k;
	cal_pull_t *o = pattern;
	hfi_sat_t *s = d->state;
	if (s->status != HFI_TRACKING) {
		return (hfi_drive_t){.mode = s->status == HFI_ACQUIRING ? HFI_PROBE : HFI_END};
	}
	float t = o->periods++ * d->cfg->dt;
	if (t == 0.f) {
		o->slow = o->mark = s->angle;
		if (o->blind) {
			// An angle that wanders would take the current with it
			// and throw the rotor about.
			turn_carrier(s);
		}
	}
	float ahead = s->angle - o->slow;
	utils_norm_angle_rad_call(&ahead);
	o->slow += d->cfg->dt * (1.f / CAL_AGO) * ahead;
	utils_norm_angle_rad_call(&o->slow);
	if (!o->fall) {
		float stiff = s->volts / s->ripple;
		o->hold.stiff = t == 0.f ? stiff : o->hold.stiff + d->cfg->dt * (1.f / CAL_STIFF) * (stiff - o->hold.stiff);
	}
	float level = t * (1.f / CAL_RAMP);
	if (o->fall) {
		level = 1.f - (o->periods - o->fall) * d->cfg->dt * (1.f / CAL_RAMP);
		if (level <= 0.f) {
			if (s->saliency < CAL_STRONG) {
				return (hfi_drive_t){.mode = HFI_END};
			}
			if (quiet(o, d->cfg->dt) || level < -CAL_SETTLE * (1.f / CAL_RAMP)) {
				o->slid = o->slow - o->held;
				utils_norm_angle_rad_call(&o->slid);
				return (hfi_drive_t){.mode = HFI_END};
			}
			level = 0.f;
		}
	} else if (level >= 1.f) {
		level = 1.f;
		if ((!o->blind && quiet(o, d->cfg->dt)) || t > CAL_RAMP + CAL_HOLD) {
			o->fall = o->periods;
			o->held = o->slow;
			if (!o->blind) {
				bool flip;
				o->hold.lag = fold(o->held - o->to, &flip) * s->saliency;
			}
			o->still = 0;
		}
	}
	ahead *= CAL_LEAD;
	float at = o->to - s->angle - (ahead > CAL_BAND ? CAL_BAND : ahead < -CAL_BAND ? -CAL_BAND : ahead);
	const hfi_settings_t *c = d->cfg;
	level *= min_f(CAL_ALIGN_CURRENT * c->current, CAL_ALIGN_FLUX * c->flux / (c->lq - c->ld + 1e-9f));
	return (hfi_drive_t){.mode = HFI_PROBE, .id = level * cosf(at), .iq = level * sinf(at)};
}

// slid is how far the rotor went on once the current was gone.
static bool pull(hfi_fixture_t *d, float to, float *slid, cal_hold_t *hold) {
	hfi_sat_t *s = d->state;
	cal_pull_t o = {.to = to};
	// The scan before this pull found the rotor by its pole vector. The
	// estimator would follow a line that is not the rotor.
	o.blind = s->polar;
	hfi_sat_init(s, d->cfg, (hfi_cal_t){0});
	s->raw = true;
	s->share = 1.f;
	s->sweeps = CAL_SWEEPS;
	bool done = d->execute(d, pull_step, &o);
	s->open = false;
	*slid = o.slid;
	*hold = o.hold;
	return done;
}

static inline hfi_vec_t mul(hfi_vec_t a, hfi_vec_t b) {
	return (hfi_vec_t){a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x};
}

static inline hfi_vec_t conj_v(hfi_vec_t a) {
	return (hfi_vec_t){a.x, -a.y};
}

static hfi_vec_t unit(float angle) {
	return (hfi_vec_t){cosf(angle), sinf(angle)};
}

// Whether a point of the profile has its steps for either sign.
static bool load_full(const cal_load_t *o, int level) {
	return o->bin[0][level - 1].w > CAL_MIN_STEPS && o->bin[1][level - 1].w > CAL_MIN_STEPS;
}

// The steps that a point has for both signs together.
static float load_steps(const cal_load_t *o, int level) {
	return o->bin[0][level - 1].w + o->bin[1][level - 1].w;
}

// The d current that belongs to a q current, both in steps. Its share of the q current grows up to the last
// point, as in use.
static float load_d(const cal_load_t *o, float q) {
	float along = fabsf(q) < HFI_SAT_POINTS ? fabsf(q) : HFI_SAT_POINTS;
	float id = o->bias * along * along * (1.f / HFI_SAT_POINTS);
	return o->bias < 0.f ? id : max_f(id, o->least / o->step);
}

// Add the steps since the last period to a point.
static void load_count(const cal_load_t *o, cal_bin_t *b, const hfi_sat_t *s, float q) {
	hfi_vec_t p = mul(s->sum[0], o->from), r = mul(s->sum[2], o->from);
	b->p.x += p.x;
	b->p.y += p.y;
	b->q.x += s->sum[1].x;
	b->q.y += s->sum[1].y;
	b->r.x += r.x;
	b->r.y += r.y;
	b->w += s->pole_sq;
	b->at += s->pole_sq * fabsf(q);
}

static void load_next(hfi_sat_t *s) {
	s->sum[0] = s->sum[1] = s->sum[2] = (hfi_vec_t){0};
	s->pole_sq = 0.f;
}

// Let the current fall before the bridge brakes. It can swing through zero on the way.
static hfi_drive_t load_rest(hfi_fixture_t *d, cal_load_t *o, int k) {
	const hfi_sat_t *s = d->state;
	float left = s->current.x * s->current.x + s->current.y * s->current.y;
	o->rest = left < .0625f * d->cfg->current * d->cfg->current ? o->rest - 1 : CAL_REST;
	bool end = !o->rest || k >= 2 * CAL_PERIODS_MAX;
	return (hfi_drive_t){.mode = end ? HFI_END : HFI_OPEN, .volts = o->volts};
}

// Reverse the q current between either sign of each point of the profile,
// from the top down, with the carrier turning through all directions.
// Each period is counted at the point nearest to its current. The
// current reverses as fast as the voltage moves it, too fast for a free
// rotor to follow, and once it has given the rotor as much momentum as it
// took away: what CAL_STAY periods at the point give. A current that
// stops short of the point, or is late, then takes as much longer, and
// the rotor stays where it is. A slow current fills the points below on
// its way, and those are left out.
static hfi_drive_t load_step(hfi_fixture_t *d, void *pattern, int k) {
	cal_load_t *o = pattern;
	hfi_sat_t *s = d->state;
	float q = (s->axis.x * s->current.y - s->axis.y * s->current.x) / o->step;
	int n = (int)(fabsf(q) + .5f);
	// The steps since the last period belong to the present current,
	// unless it is on its way.
	if (n <= HFI_SAT_POINTS && fabsf(q - o->was) < CAL_NEAR && !o->rest) {
		load_count(o, n ? &o->bin[q < 0.f][n - 1] : &o->idle, s, q);
	}
	o->was = q;
	load_next(s);
	if (o->rest) {
		return load_rest(d, o, k);
	}
	// Momentum that the rotor has from this point of the profile, in
	// steps of the profile times periods.
	o->moved += q;
	float gone = o->way * o->moved;
	if (o->level ? gone >= (o->closing ? 0.f : o->top) : k >= CAL_IDLE) {
		if (!o->level || o->closing) {
			// The rotor is at rest. A current that did not get to its
			// point needs more momentum for that. The next point that
			// needs steps begins with the sign that this one ended with.
			int next = o->level ? o->level : HFI_SAT_POINTS;
			float top = .5f * CAL_STAY * next;
			if (o->level && !load_full(o, next)) {
				top = load_steps(o, next) - o->had < CAL_WAVES * CAL_GROWN ? 2.f * o->top : o->top;
			} else {
				while (next && (next == o->level || load_full(o, next))) {
					top = .5f * CAL_STAY * --next;
				}
			}
			o->done = !next;
			o->level = next;
			o->closing = false;
			o->waves = 0;
			o->moved = 0.f;
			o->top = top;
			o->had = next ? load_steps(o, next) : 0.f;
		} else {
			// Every few waves the rotor comes to rest.
			o->way = -o->way;
			o->closing = o->way > 0 && ++o->waves >= CAL_WAVES;
		}
	}
	if (o->done || k >= CAL_PERIODS_MAX) {
		o->rest = CAL_REST;
		return (hfi_drive_t){.mode = HFI_OPEN, .volts = o->volts};
	}
	// The d current follows the q current that flows, as it does in use.
	return (hfi_drive_t){.mode = HFI_OPEN, .id = load_d(o, q) * o->step,
			.iq = o->way * o->level * o->step, .volts = o->volts};
}

// One point of the profile with negative d current. That pushes a free rotor away from it, so this is short.
// The d current rises first and stays. Then the q current has the one sign, the other for twice as long, and the
// first again until the rotor is at rest.
static hfi_drive_t part_step(hfi_fixture_t *d, void *pattern, int k) {
	cal_load_t *o = pattern;
	hfi_sat_t *s = d->state;
	float q = (s->axis.x * s->current.y - s->axis.y * s->current.x) / o->step;
	float id = (s->axis.x * s->current.x + s->axis.y * s->current.y) / o->step, to = load_d(o, o->level);
	bool near = fabsf(id - to) < CAL_NEAR_D;
	if (!o->rest) {
		if (k < CAL_IDLE) {
			load_count(o, &o->idle, s, q);
		} else if (o->waves && near && fabsf(q - o->was) < CAL_NEAR && fabsf(fabsf(q) - o->level) < .5f) {
			load_count(o, &o->bin[q < 0.f][o->level - 1], s, q);
		}
	}
	o->was = q;
	load_next(s);
	if (o->rest) {
		return load_rest(d, o, k);
	}
	hfi_drive_t drive = {.mode = HFI_OPEN, .volts = o->volts};
	if (k < CAL_IDLE) {
		return drive;
	}
	drive.id = to * o->step;
	if (!o->waves) {
		if (!near && k < CAL_IDLE + CAL_RISE) {
			return drive;
		}
		o->waves = 1;
	} else {
		o->moved += q;
		if (o->way * o->moved >= (o->waves > 2 ? 0.f : o->top)) {
			o->way = -o->way;
			o->waves++;
		}
		if (o->waves > 3 || k >= CAL_PERIODS_MAX) {
			o->rest = CAL_REST;
			drive.id = 0.f;
			return drive;
		}
	}
	drive.iq = o->way * o->level * o->step;
	return drive;
}

// From d = G0 r + G2 conj(r), the two sums are P = G0 R + G2 W and
// Q = G0 W + G2 conj(R). The angle of G2 is twice that of the axis of
// largest response. The axis turns one way for positive q current and as
// far the other way for negative, so seen from the pole the response
// across it is half the difference of the two.

static bool load_sum(const cal_load_t *o, cal_turn_t *sum, float *weakest) {
	*weakest = 1.f;
	for (int k = 0; k < HFI_SAT_POINTS; k++) {
		hfi_vec_t g[2];
		float g0 = 0.f, g2 = 0.f, at = 0.f;
		for (int i = 0; i < 2; i++) {
			const cal_bin_t *b = &o->bin[i][k];
			float det = b->w * b->w - (b->r.x * b->r.x + b->r.y * b->r.y);
			if (!(b->w > CAL_MIN_STEPS && det > .1f * b->w * b->w)) {
				return false;
			}
			hfi_vec_t qr = mul(b->q, b->r), pr = mul(b->p, conj_v(b->r));
			g[i] = (hfi_vec_t){(b->p.x * b->w - qr.x) / det, (b->p.y * b->w - qr.y) / det};
			g0 += (b->q.x * b->w - pr.x) / det;
			g2 += sqrtf(g[i].x * g[i].x + g[i].y * g[i].y);
			at += .5f * b->at / b->w;
		}
		hfi_vec_t turn = {(g[0].x + g[1].x) / g0, (g[0].y - g[1].y) / g0};
		if (o->bias < 0.f) {
			// The carrier is tilted in proportion to the q current.
			turn = mul(turn, unit(-2.f * HFI_SAT_TILT * at * (1.f / HFI_SAT_POINTS)));
		}
		sum->turn[k].x += turn.x;
		sum->turn[k].y += turn.y;
		sum->at[k] += at;
		float saliency = 2.f * g2 / (g0 + g2);
		if (saliency < *weakest) {
			*weakest = saliency;
		}
	}
	sum->count++;
	return true;
}

// What a carrier on the pole draws across itself, of the G0 + G2 that it
// draws along itself, is x (cross[0] + cross[1] x) with the q current at x
// parts of the largest. Fit both terms to the currents that were reached.
static bool load_fit(const cal_turn_t *sum, float *cross, float *weakest) {
	*weakest = 1.f;
	float s11 = 0.f, s12 = 0.f, s22 = 0.f, t1 = 0.f, t2 = 0.f;
	for (int k = 0; k < HFI_SAT_POINTS; k++) {
		float along = 1.f + sum->turn[k].x / sum->count;
		// What is left of the saliency for an estimate on the pole.
		float left = 2.f - 2.f / along;
		if (left < *weakest) {
			*weakest = left;
		}
		float found = sum->turn[k].y / sum->count / along;
		float x = sum->at[k] / sum->count * (1.f / HFI_SAT_POINTS), xx = x * x;
		s11 += xx;
		s12 += xx * x;
		s22 += xx * xx;
		t1 += x * found;
		t2 += xx * found;
	}
	// Currents that are all alike do not tell the terms apart.
	float det = s11 * s22 - s12 * s12;
	if (!(det > .01f * s11 * s22)) {
		return false;
	}
	cross[0] = (t1 * s22 - t2 * s12) / det;
	cross[1] = (t2 * s11 - t1 * s12) / det;
	return true;
}

static void report(const cal_turn_t *sum, hfi_cal_points_t *out) {
	for (int k = 0; k < HFI_SAT_POINTS; k++) {
		float along = 1.f + sum->turn[k].x / sum->count;
		out->x[k] = sum->at[k] / sum->count * (1.f / HFI_SAT_POINTS);
		out->cross[k] = sum->turn[k].y / sum->count / along;
		out->left[k] = 2.f - 2.f / along;
	}
	out->count = sum->count;
}

// From the scan to the drive under load
static bool load_drive(hfi_fixture_t *d, cal_load_t *o, hfi_drive_t (*step)(hfi_fixture_t *, void *, int)) {
	hfi_sat_t *s = d->state;
	o->from = unit(-2.f * s->angle);
	hfi_sat_set_volts(s, o->carrier);
	turn_carrier(s);
	load_next(s);
	bool done = d->execute(d, step, o);
	s->open = false;
	return done;
}

// Measure the points one at a time in parts, and find the rotor again before each. north is the sign of the
// response of the pole, which tells the ends of the line apart when the rotor moved far.
static bool load_parts(hfi_fixture_t *d, cal_load_t *o, float north) {
	hfi_sat_t *s = d->state;
	float pole = s->angle;
	int way = 1;
	for (o->level = HFI_SAT_POINTS; o->level; o->level--) {
		o->top = .5f * CAL_STAY * o->level;
		for (int i = 0; !load_full(o, o->level); i++) {
			if (i == CAL_PARTS) {
				return true;
			}
			if (o->waves) {
				if (!scan(d)) {
					return false;
				}
				bool other;
				float moved = fold(s->angle - pole, &other);
				if (s->snr > HFI_SAT_POLE_CONFIDENCE && (other ? -s->pole : s->pole) * north < 0.f) {
					moved += moved > 0.f ? -(float)M_PI : (float)M_PI;
				}
				pole += moved;
				utils_norm_angle_rad_call(&pole);
				s->angle = pole;
			}
			// What a part leaves of the motion, the next one begins with the other sign
			o->way = way;
			way = -way;
			o->waves = o->rest = 0;
			o->moved = o->was = 0.f;
			const cal_bin_t *b = &o->bin[0][o->level - 1], *c = &o->bin[1][o->level - 1];
			float had[2] = {b->w, c->w};
			if (!load_drive(d, o, part_step)) {
				return false;
			}
			if (min_f(b->w - had[0], c->w - had[1]) < CAL_WAVES * CAL_GROWN) {
				// The current did not get there
				o->top *= 2.f;
			}
		}
	}
	o->done = true;
	return true;
}

// Measure under load with the rotor at the angle that the estimator has,
// and add the result to the sum.
static hfi_cal_result_t load(hfi_fixture_t *d, float bias, float least, float north, cal_turn_t *sum, float *weakest) {
	_Static_assert(sizeof(cal_load_t) <= HFI_CAL_SCRATCH, "The load test needs more scratch");
	cal_load_t *op = (cal_load_t *)d->scratch;
	hfi_sat_t *s = d->state;
	*op = (cal_load_t){.bias = bias, .way = 1, .volts = d->volts, .least = least * d->load,
			.step = d->load * hfi_sat_span(bias, least) * (1.f / HFI_SAT_POINTS)};
	// The carrier is the unit of the measurement. It has to fit beside
	// the voltage that drives the current.
	op->carrier = min_f(s->volts, d->carrier);
	if (!(bias < 0.f ? load_parts(d, op, north) : load_drive(d, op, load_step))) {
		return HFI_CAL_ABORTED;
	}
	bool fit = op->done && load_sum(op, sum, weakest);
	if (fit) {
		// What an estimate on the pole has along the profile, and
		// without q current.
		float cross[HFI_SAT_TERMS], left;
		if (load_fit(sum, cross, &left)) {
			*weakest = left;
		}
		const cal_bin_t *b = &op->idle;
		float det = b->w * b->w - (b->r.x * b->r.x + b->r.y * b->r.y);
		if (b->w > .25f * CAL_MIN_STEPS && det > .1f * b->w * b->w) {
			hfi_vec_t qr = mul(b->q, b->r), pr = mul(b->p, conj_v(b->r));
			float g2 = (b->p.x * b->w - qr.x) / det, g0 = (b->q.x * b->w - pr.x) / det;
			left = 2.f * g2 / (g0 + g2);
			if (left < *weakest) {
				*weakest = left;
			}
		}
	}
	return fit ? HFI_CAL_OK : HFI_CAL_FIT;
}

// How far the scan is from where the rotor should be. The rotor stayed
// where it was pulled to, or it went on as the estimator saw, whichever
// the scan is nearer to. The estimator can see a slide that was none.
static float place(float off, float *slid, bool *flip) {
	bool other;
	float stayed = fold(off, &other), went = fold(off - *slid, flip);
	if (fabsf(stayed) > fabsf(went)) {
		return went;
	}
	*slid = 0.f;
	*flip = other;
	return stayed;
}

// The slots of the stator make both responses of the carrier swing six
// times in a turn of the rotor: the one along the carrier as the cosine of
// six times the angle, and the one across it, which the estimator takes
// for an angle, as the sine. The holds are a fifth of that swing apart. A
// rotor that cogs or sticks lags the current as well, which only the
// angle shows. So the two must agree in sign, and the smaller one counts.
static float slots(const cal_hold_t *hold, float to) {
	float ls = 0.f, lc = 0.f, vc = 0.f, v = 0.f;
	for (int i = 0; i < CAL_PLACES; i++) {
		float at = 6.f * (to + i * CAL_PLACE), sn = sinf(at), cs = cosf(at);
		ls -= hold[i].lag * sn;
		lc += hold[i].lag * cs;
		vc -= hold[i].stiff * cs;
		v += hold[i].stiff;
	}
	float a = (2.f / CAL_PLACES) * ls, b = 2.f * vc / v;
	// The sine alone fits the angles that the slots give.
	if (fabsf(lc) > CAL_SLOT_SINE * fabsf(ls) || !(a * b > 0.f)) {
		return 0.f;
	}
	return fabsf(a) < fabsf(b) ? a : b;
}

// Scan, pull the rotor to a known angle and scan again. The second scan
// has a known pole. It gives the sign of the saturation and the saliency.
// Then measure how load turns the axis of largest response, and whether d
// current keeps more of the saliency.
hfi_cal_result_t hfi_calibrate(hfi_fixture_t *d, hfi_cal_t *result) {
	hfi_sat_t *s = d->state;
	d->prefer = 0;
	if (!scan(d)) {
		return s->status == HFI_NO_RESPONSE ? HFI_CAL_WEAK : HFI_CAL_ABORTED;
	}
	// A rotor found by its pole vector stays found that way.
	d->prefer = s->polar;
	float angle = s->angle + CAL_TURN, to, off, slid;
	utils_norm_angle_rad_call(&angle);
	to = angle;
	bool flip;
	cal_hold_t hold[CAL_PLACES];
	for (int i = 0;; i++) {
		if (!pull(d, to, &slid, &hold[0])) {
			return HFI_CAL_ABORTED;
		}
		if (!scan(d)) {
			return s->status == HFI_NO_RESPONSE ? HFI_CAL_WEAK : HFI_CAL_ABORTED;
		}
		d->prefer = s->polar ? 1 : -1;
		off = place(s->angle - angle, &slid, &flip);
		if (fabsf(off) < CAL_ALIGNED) {
			break;
		}
		// The pole vector is the rotor, wherever the current left it.
		if (s->polar && fabsf(off) < CAL_BEHIND) {
			break;
		}
		if (i == CAL_TRIES - 1 || fabsf(off) > CAL_BEHIND) {
			return HFI_CAL_MOTION;
		}
		// A rotor at rest away from the current stays as far from it
		// wherever the current goes: friction holds it there, or the
		// reluctance of a rotor with much saliency. Lead the current by
		// as much.
		to -= off;
	}
	float lead = to - angle;
	// Dead time shows as a pole toward the nearest phase. It can outweigh
	// the pole of a rotor that saturates little, but not over the places
	// that the rotor goes to: they are spread over the phases.
	float north = flip ? -s->pole : s->pole, spread = s->pole * s->pole / (s->snr * s->snr + 1e-9f);
	if (!s->polar && s->saliency < CAL_WEAKEST) {
		return HFI_CAL_WEAK;
	}
	if (flip) {
		// Report the pole, not the line.
		s->angle += s->angle > 0.f ? -(float)M_PI : (float)M_PI;
	}
	hfi_cal_t cal = {.invert = (s->pole < 0.f) != flip, .load = d->load};
	// The rotor is where it was pulled to and went on to. The line of
	// largest response can lie some way off the pole, and a current across
	// that line would turn the rotor. Later scans tell how far the rotor
	// moved.
	float pole = angle + slid, first = s->angle - slid, line = s->angle, best = 0.f, weakest;
	bool polar = s->polar;
	if (polar) {
		pole = first = s->angle;
	}
	utils_norm_angle_rad_call(&pole);
	cal_turn_t sum = {0};
	// The least d current that keeps most of the saliency. A motor that has
	// too little with all of it gets a part that stays without load.
	static const float bias[] = {0.f, .3f, .6f, .6f}, least[] = {0.f, 0.f, 0.f, .6f};
	bool reluctance = !polar && (d->cfg->lq - d->cfg->ld) * d->load > CAL_RELUCTANCE * d->cfg->flux;
	for (int i = 0; i < 4 && best < (i < 3 ? CAL_STRONG : CAL_ENOUGH); i++) {
		if (i) {
			if (!scan(d)) {
				return HFI_CAL_ABORTED;
			}
			bool other;
			float turn = fold(s->angle - line, &other);
			pole += turn;
			line += turn;
			utils_norm_angle_rad_call(&pole);
		}
		s->angle = pole;
		cal_turn_t one = {0};
		float share = reluctance ? CAL_RELUCTANCE_BIAS : bias[i];
		hfi_cal_result_t code = load(d, share, least[i], cal.invert ? -1.f : 1.f, &one, &weakest);
		if (code == HFI_CAL_FIT && !reluctance && i != 2) {
			best = i == 3 ? best : 0.f;
			continue;
		}
		if (code) {
			return code;
		}
		if (i != 2 || !(best > weakest || (best > CAL_KEEP * weakest && best > CAL_KEEP_LEAST))) {
			best = weakest;
			cal.bias = share;
			cal.floor = least[i];
			sum = one;
		}
		if (reluctance) {
			break;
		}
	}
	cal_quiet_t scans;
	int levels[2] = {CAL_LEVELS, CAL_LEVELS};
	for (int i = 1; i < CAL_PLACES; i++) {
		float next = angle + i * CAL_PLACE;
		utils_norm_angle_rad_call(&next);
		if (!pull(d, next + lead, &slid, &hold[i]) || !quiet_scans(d, &scans) || !scan(d)) {
			return HFI_CAL_ABORTED;
		}
		bool other;
		if (fabsf(place(s->angle - first - i * CAL_PLACE, &slid, &other)) > CAL_PLACE_NEAR) {
			break;
		}
		next += slid;
		if (polar) {
			next += fold(s->angle - next, &other);
		}
		north += other ? -s->pole : s->pole;
		spread += s->pole * s->pole / (s->snr * s->snr + 1e-9f);
		float floor = cal.floor;
		pole = s->angle = next;
		quiet_add(&scans, pole, levels);
		cal_turn_t one = {0};
		hfi_cal_result_t code = load(d, cal.bias, floor, north, &one, &weakest);
		if (code == HFI_CAL_FIT) {
			break;
		}
		if (code) {
			return code;
		}
		for (int k = 0; k < HFI_SAT_POINTS; k++) {
			sum.turn[k].x += one.turn[k].x;
			sum.turn[k].y += one.turn[k].y;
			sum.at[k] += one.at[k];
		}
		sum.count++;
	}
	if (!load_fit(&sum, cal.cross, &weakest)) {
		return HFI_CAL_FIT;
	}
	// A rotor that the estimator did not follow tells nothing of the slots.
	cal.slot = polar || sum.count < CAL_PLACES ? 0.f : slots(hold, to);
	if (north * north < HFI_SAT_POLE_CONFIDENCE * HFI_SAT_POLE_CONFIDENCE * spread) {
		return HFI_CAL_AMBIGUOUS;
	}
	cal.invert = north < 0.f;
	d->reference = d->cfg->current;
	for (int i = CAL_SPARE; sum.count == CAL_PLACES && i < levels[cal.invert]; i++) {
		d->reference *= CAL_QUIETER;
	}
	// Report the pole for the caller to compare with the rotor.
	s->angle = pole;
	if (d->points) {
		report(&sum, d->points);
	}
	*result = cal;
	return HFI_CAL_OK;
}
