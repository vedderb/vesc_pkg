// Copyright 2024 Lukas Hrazky
//
// This file is part of the Refloat VESC package.
//
// Refloat VESC package is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by the
// Free Software Foundation, either version 3 of the License, or (at your
// option) any later version.
//
// Refloat VESC package is distributed in the hope that it will be useful, but
// WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY
// or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
// more details.
//
// You should have received a copy of the GNU General Public License along with
// this program. If not, see <http://www.gnu.org/licenses/>.

#pragma once

#include "conf/datatypes.h"
#include "motor_control.h"
#include "motor_data.h"
#include "state.h"
#include "time.h"

typedef enum {
    HAPTIC_FEEDBACK_NONE = 0,
    HAPTIC_FEEDBACK_DUTY_SPEED,
    HAPTIC_FEEDBACK_DUTY_CONTINUOUS,
    HAPTIC_FEEDBACK_ERROR_TEMPERATURE,
    HAPTIC_FEEDBACK_ERROR_VOLTAGE,
    HAPTIC_FEEDBACK_ERROR_FATAL,
} HapticFeedbackType;

typedef struct {
    const CfgHapticFeedback *cfg;
    float duty_solid_threshold;
    float str_poly_b;
    float str_poly_c;

    HapticFeedbackType type_playing;
    time_t tone_timer;
    bool is_playing;
    bool can_change_type;

    // One-shot confirmation tone (e.g. wheelie mode switch via the wheelie button,
    // see mode_switch_update() in main.c). Mutually exclusive with the alert tones
    // above in practice: those only ever play in STATE_RUNNING, this only outside it.
    // Uses motor_control_play_tone()/stop_tone() directly (not motor_control_play_click(),
    // whose intensity (mc->click_current) defaults to 0A / "stealthy" and would make this
    // silent by default) so it has its own guaranteed-audible minimum intensity, see
    // TONE_MODE_CURRENT_MIN in haptic_feedback.c.
    time_t mode_switch_tone_timer;
    uint8_t mode_switch_tone_clicks_left;
    bool mode_switch_tone_sustained;
    bool mode_switch_tone_on;
} HapticFeedback;

void haptic_feedback_init(HapticFeedback *hf);

void haptic_feedback_configure(HapticFeedback *hf, const RefloatConfig *cfg);

void haptic_feedback_update(
    HapticFeedback *hf,
    MotorControl *mc,
    const State *state,
    const MotorData *md,
    const AlertTracker *at,
    const Time *time
);

/**
 * Starts a one-shot confirmation tone (audible, via foc_play_tone with the notification
 * frequency/strength): `clicks` short clicks, or (if `sustained`) a single longer tone.
 * Call haptic_feedback_mode_switch_update() every tick afterwards to play it out.
 */
void haptic_feedback_play_mode_switch(
    HapticFeedback *hf, const Time *time, uint8_t clicks, bool sustained
);

/**
 * Services a tone started by haptic_feedback_play_mode_switch(). Call once per
 * main-loop tick.
 */
void haptic_feedback_mode_switch_update(HapticFeedback *hf, const Time *time);

/**
 * Refreshes the audible horn at haptic.horn.strength while on, or stops it when off.
 * Call on every main-loop tick while the horn is active.
 */
void haptic_feedback_horn(HapticFeedback *hf, bool on);
