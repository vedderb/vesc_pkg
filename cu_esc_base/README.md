# CU Core ESC

Power modes and controller setup for a Charged Up screen or iOS app. Install
CU Core ESC on the **motor controller**, running **VESC firmware 6.00 or 7.00**.
The same package detects the installed firmware automatically.

Power Modes, saved speed/current limits, Neutral, Reverse and kids limits work
on both versions. Motor Wizard, calibration, VALUES and cruise require 7.00.
On 6.00, use VESC Tool's own setup tools; physical throttle and brake inputs
remain under the controller's configured application. The package takes over
the controller's reverse and cruise button inputs: reverse follows the Reverse
mode and the cruise button is not used. On a dual-controller vehicle running
6.00, install the package on each controller; 6.00 does not pass the limits
over CAN.

Updating the controller from 6.00 to 7.00 erases the package and its saved
modes and kids settings. Note them first, then reinstall and set them again.

CU Core ESC and CU Wheelie replace one another. For a stock Express T connected
by CAN, install Express Core on the Express T as well.

## Install

1. Connect VESC Tool to the motor controller and confirm firmware 6.00 or 7.00.
2. Back up the motor configuration and existing package.
3. Install `cu_esc_base.vescpkg` through **VESC Packages**.
4. Power-cycle the controller so CU Core ESC loads its original limits.
5. Check wheel diameter, motor poles and gearing, then set your mode limits.

CU Core ESC starts in Neutral until a display selects a mode. Neutral blocks drive
current and retains braking.

## Power modes

The CUP-3.5 screen, Charged Up iOS app and VESC Tool package page edit the same
saved mode table. Power is a percentage of forward motor current. Speed is
stored in km/h. The screen and iOS app use your selected units; the VESC Tool
package editor labels speed in km/h. A mode cannot raise the
controller's underlying current or speed limits.

| Mode | Default power | Default speed limit |
| --- | --- | --- |
| Reverse | 50% | 15 km/h |
| 1 | 50% | 20 km/h |
| 2 | 60% | 25 km/h |
| 3 | 100% | 250 km/h |

Mode 3's high default leaves the controller's original speed limit in effect.
Set limits for your vehicle before riding.

On 7.00, braking cancels cruise. Kids limits and the last applied mode limits stay in
effect if the screen disconnects. Turn kids mode off explicitly to release
its limits. Kids watt limits apply to each controller separately.

Select a riding mode before writing the motor configuration from VESC Tool.
Neutral holds forward current at zero, and a write in Neutral saves that.

## Motor Wizard and calibration

These package services require firmware 7.00.

Use the screen's Detection and Setup page through direct controller Bluetooth
or a compatible Charged Up CAN link. Start in Neutral with the motor stopped.
Release both controls. Setup supports UART-only, ADC and ADC + UART with
Current or Current No Reverse Brake ADC2 control. It keeps the selected
application and holds drive output until **END**. Release both controls before
ending setup; the controller stays in Neutral.

Motor Wizard uses VESC Tool's motor-size presets and native controller
measurements. Detection can rotate the motor. Secure it and keep clear before
starting. A successful detection saves the tune after checking the results and
reading the configuration back.

Detection preserves application settings, battery limits, speed settings and
switching frequency. It may lower motor current to the selected preset's
limit, but cannot raise the existing caps. Encoder setups are rejected. A failed
Hall detection does not replace an existing Hall tune with sensorless operation.
Saved VALUES are transferred into the controller's configuration before
detection, so an older current override cannot replace the detected limit
after a restart.

**STOP** or a lost setup connection cancels detection and restores the previous
configuration. Measurements may take time to stop; wait for **END**. If
restoration fails, output stays held and **END** retries it.

Motor measurement previews and Hall checks do not save a tune. Throttle/brake
calibration saves the verified endpoints without enabling ADC control. IMU
setup is available when the sensor is present; cart mode hides those options.

## Editing settings in VESC Tool

CU Core ESC applies mode limits as temporary motor settings. Do not save an active
mode or Neutral as the controller's underlying motor configuration.

Before editing or backing up the underlying motor configuration, remove CU Core ESC,
restart the controller and read its settings again. Reinstall CU Core ESC and
power-cycle afterward. Use CU Core ESC's mode editor for ordinary power and speed
changes.

Motor Wizard presets follow [VESC Tool](https://github.com/vedderb/vesc_tool/blob/53dd253c9e3b60a38584d776d4dadcc14b51b0a4/mobile/SetupWizardFoc.qml).
See `LICENSE.txt` for the GPLv3 license and retain the source attribution notices.

## Build from source

Requires Python 3.9+, Make and VESC Tool. Also install `arm-none-eabi-gcc`
and `arm-none-eabi-objcopy` for the native helpers.
Build from the root of the full repository so the shared `cu_tools/` folder is
included:

```sh
make -C cu_esc_base VESC_TOOL=/path/to/vesc_tool
```

Output: `cu_esc_base/cu_esc_base.vescpkg`. See the
[build options](https://github.com/chargedup3d/vesc-packages#build-from-source)
for tool paths, versioning and archive builds.

The build compiles separate native helpers for the 6.00 and 7.00 interfaces.
The package selects the matching implementation before loading a helper.

For the firmware 6.00 profile math and storage checks:

```sh
make -C cu_esc_base/compat6 test
```

This uses a host C compiler with AddressSanitizer and UndefinedBehaviorSanitizer.
