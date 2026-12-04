# CU Dash

The dashboard package for the CUP-3.5 screen. Shows live controller data, with
bike and cart modes, selectable themes, power modes and controller setup.

Get the [CUP-3.5 screen from Charged Up 3D](https://chargedup3d.com/products/bike-e-scooter-advanced-display-3-5).

## Install

Install `cu_dash.vescpkg` on a screen that reports **CUP-3.5** in VESC Tool.
It must already have Charged Up screen firmware and the enlarged Lisp
partition. Installing this package does not update the screen's native firmware.
Controller APPUI forwarding also needs gateway support in that firmware.

Back up the existing package and settings, install the file through
**VESC Packages**, then power-cycle the screen. Updating the package keeps
saved screen settings.

## Connect

Tap **Tap to find a controller** to open Detection and Setup. Connect directly
over controller Bluetooth, or select a Charged Up link on the controller's CAN
bus. Use CU Express Core for a stock Express T. CU Express Link, CU IO Link
and CU IMU boards use their matching packages.

Standard VESC telemetry works without a controller package, including the
Flipsky 75100 on firmware 6.00 and 7.00. Power-mode editing needs CU Core ESC
(firmware 6.00 or 7.00) or CU Wheelie (7.00). Motor Wizard needs either package
on 7.00. Available setup options depend on the controller package and connection.

## Cart mode and themes

Cart mode starts with the cart theme and hides bike functions such as CU Wheelie
and IMU setup. You can choose a different theme and stay in cart mode.

Open Quick Settings to change brightness or Power Modes. Day and night
brightness are saved separately. The toggle in Power Modes shows or hides the
mode button on the live screen.

## Change a mode's power or speed

With CU Core ESC or CU Wheelie connected, stop and select Neutral. Disarm
CU Wheelie before editing. Open **Power Modes**, choose a mode, then select
**POWER** or **SPEED**.

Power is a percentage of forward motor current. Speed uses the screen's MPH
or KPH setting. **SAVE MODE** saves to the controller and confirms its value.
**RELOAD** discards your edits. Save or reload before selecting another field
or mode.

To edit from VESC Tool while connected to the screen, open its custom page and
choose **Power Modes** in the Page menu. It reads and saves the same controller
values as the touchscreen, Charged Up iOS app and controller package page.
A save is confirmed only after the controller replies. If another editor changes
a value while you are editing, choose **Reload** before saving again.

Power modes cannot raise the controller's underlying limits. The separate stock
controller fallback fields under Hardware apply only without a CU package.

## Setup and help

Detection and Setup includes Motor Wizard, Hall checks and throttle/brake
calibration when supported by the controller and connection. Motor detection
can turn the motor: secure it, keep clear and wait for **END** before leaving
setup.

Tap the help button at the bottom right for common connection and setup questions.

If the screen finds the controller's Bluetooth but shows no data, check the
controller's UART settings in VESC Tool. Controllers with Bluetooth built into
the board, such as the Flipsky 75100 V2, connect it to the permanent UART:
turn on the permanent UART setting in VESC Tool's **App Settings** and write
the app configuration. A firmware update or settings restore can turn it off.

Font credits and license notices are in `FONT-NOTICES.txt`.

## Build from source

Requires Python 3.9+, Make and VESC Tool.
Build from the root of the full repository so the shared `cu_tools/` folder is
included:

```sh
make -C cu_dash VESC_TOOL=/path/to/vesc_tool
```

Output: `cu_dash/cu_dash.vescpkg`. See the
[build options](https://github.com/chargedup3d/vesc-packages#build-from-source)
for tool paths, versioning and archive builds.

## License

GPL-3.0-or-later. See `LICENSE.txt` and `NOTICE.txt` for terms and credits.

## VESC Tool settings

The Page menu contains **Dash page**, **Ride page**, **Charging**, **Hardware**
and **Power Modes**. Under **Hardware**, settings are grouped into General,
Appearance, Buttons, Connections and Advanced. **Dash page** edits one dashboard
reading at a time. Hardware buttons are disabled by default; enable them after
wiring the buttons. Open **Detection and Setup** on the touchscreen for motor
and control calibration.

The page refreshes its settings automatically, including units,
theme, day/night brightness, button assignments and mode-button visibility.
It keeps text being edited and ignores incomplete replies. Save is confirmed
by reading the screen's stored settings; a missing reply stays unconfirmed.
