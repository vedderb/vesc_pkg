# Saturation Detection

Measures what LC-HFI, the saturated flux observer and the saturation model need, and plots the saturation that it found. The motor stays on the bench with nothing on the shaft. Full Setup also detects the motor first, so that it sets up a motor from a default motor configuration.

## Getting Started

You need:

* Firmware with the raw drive of the bridge for packages.
* A detected motor. The calibrations start from its resistance, inductance and flux linkage. Full Setup detects it.
* The rotor free to turn, with nothing on the shaft.
* The motor off and at rest, and on a dual controller the other motor as well.

Press Full Setup for everything at once, see below. Or pick a calibration, press its button, look at the plots and press Apply. Each calibration uses up to the motor current limit.

| Calibration | Time | Apply writes |
|---|---|---|
| Flux Observer | about 2 s | The resistance, Ki, the dead time, Lq at low current and its drop, and selects the saturated flux observer |
| Saturation Model | about 3 s | Lq0, Ld0 and the saturation currents, scales Kp with the inductances, and uses the model for the observer, MTPA and the decoupling, and turns MTPA on when it gains 1 % |
| LC-HFI | about 15 s | The cross response profile, and selects LC-HFI as the sensor mode |

LC-HFI takes longer on a motor with little saliency.

The plot is on the left in landscape and on top in portrait, with a panel beside or below it that scrolls. Stop and the status sit above the plot, and chips above the plot pick the plot. The copy button beside the chips copies the plot as an image, in VESC Tool versions that can put an image on the clipboard and not on Android, where Qt cannot. The panel has Full Setup, the calibrations, and the result of the last one with Apply and Reload.

## Full Setup

Runs every step that a motor needs, and writes the result of each to the motor configuration before the next, as the next one starts from it:

1. **Temperature sensor:** writes the motor temperature sensor type that was picked, see below.
2. **Motor detection:** the detection of the setup wizard of VESC Tool. It measures the resistance, the inductance and the flux linkage, spinning the motor, and sets the current limits, the current controller gains and the observer gain. It is tried up to 3 times.
3. **Flux Observer**
4. **Saturation Model**
5. **LC-HFI**, when it is picked. It becomes the sensor mode.

The sheet asks for:

* **Motor:** the motor types of the setup wizard, which set the power loss.
* **Max power loss:** the detection sets the motor current limit to the current at which the resistance of the motor loses this much, within what the controller allows. The calibrations then use up to that limit.
* **Motor temperature sensor:** see below.
* **LC-HFI:** whether to calibrate it and select it.

A calibration that fails is left out, and the motor runs without it: the configuration from the steps before is complete. The setup stops when the detection fails, and when a calibration stops for a reason that the next ones would stop for as well: Stop, a motor configuration that does not allow it, no raw drive in the firmware, or a lost connection. The panel lists the steps with what each wrote, or why it failed.

### Motor Temperature Sensor

With another sensor than the configured type the firmware can read the cold motor as hot. Above the start of the motor temperature limit that limits the current, and above its end it stops the motor with a fault, which stops the detection. The detection also takes the motor temperature as the base of the temperature compensation of the resistance and the flux linkage. A KTY84 at 25 °C, about 600 Ω, reads 123 °C as the default NTC 10K, beyond the default end of 100 °C.

The sheet reads the resistance of the sensor and shows the temperature that each type gives with it, as the firmware computes it, in orange above the start of the limit and in red above its end. It suggests the type that reads closest to 25 °C, as the motor should be cold before the setup. The custom NTC and PTC are left out of the suggestion, as they read with parameters that only the user knows. When no type reads 5 to 45 °C there is no sensor or one of another kind, and it suggests Disabled. Sensors of the same kind can both read a room temperature, such as the KTY84 and the PTC 1K, and the sheet says so: then pick the one of the motor.

After writing the type the setup waits up to 5 s for the filtered temperature of the firmware to reach the new reading, before the detection takes it.

## Plots

* **Flux Q:** the measured q axis flux over the q current, with the model of the measurement and the one in the configuration.
* **Lq:** the same as the secant inductance, flux over current.
* **Flux D:** the d axis flux of each ray of the Saturation Model, with both models.
* **Cross Response:** what an LC-HFI carrier on the pole draws across itself under load, with the fit that LC-HFI uses to take it out of the angle.
* **Saliency:** the saliency that is left on the pole under load.

After the Saturation Model a table compares the measured saturation currents with the configured ones, and gives the largest flux error of each model at the measured points and the MTPA gain.

## When It Stops

A calibration that fails is tried again, up to 4 times: twice at the motor current limits, then at 75 % and at 50 % of them, with a second between the tries for the rotor to come to rest. A second try catches a motor that was not at rest or a late interrupt, and less current turns the rotor less and swings the input voltage less. It is not tried again after Stop, or when the motor configuration does not allow it, the firmware has no raw drive or the connection was lost. The status shows the try and its current, and the result which try it took. The results of a try at lower current are applied as they are, as each calibration measures up to the current it ran at.

The status says why it stopped. The common cases:

* **The rotor turned too far:** a light rotor turns more than the Saturation Model can correct for. It stops when the rotor turned more than 10° electrical during a ray, or more than 3° beyond what the current turned it, as by cogging. Lock the rotor, or lower the motor current.
* **The input voltage swung:** the ramps draw the energy of the winding from the input and return it. On a lab supply that swings the input voltage by several percent at high current. The calibration allows it within the input voltage limits of the configuration.
* **The motor is not at rest:** the motor must be off and still, and nothing else may drive it.

## Safety

The firmware keeps the protection of the bridge while the package drives it. Faults, the kill switch, the current and voltage limits, a late interrupt and a stopped package all end the drive. The calibration also stops within a second when VESC Tool stops answering, and with Stop.

## How It Works

### Flux Observer

1. Holds the rotor on phase A at three currents. That gives the resistance and the voltage that the dead time takes. The dead time voltage is lower at low current, as the switch nodes swing slower. With only two currents its rise would read as resistance.
2. On hardware with phase filters it also takes the resistance from the voltage at the phases, which leaves out the bridge, as the motor detection does. Apply writes that one when the phase filters are enabled, as the observer then uses the voltage at the phases at low speed. Otherwise it writes the one with the bridge.
3. Finds the axes of the rotor and ramps the q current up and back in both directions.
4. The flux that the ramps build gives the secant of Lq at 30 % and 70 % of the current. From those follows the saturation model of the observer.

Apply sets Ki for the same current loop bandwidth.

### Saturation Model

1. Aligns the rotor on phase A.
2. Drives triangles of current along three rays: the q axis, 45° and the negative d axis. They go up to 85 % of the current, and 60 % of it on the d axis.
3. The ramps are as fast as the voltage allows and at least 8 PWM periods long.
4. The negative polarity mirrors the ray at the d axis. The torque then turns around with it, so the rotor comes back to where it started.
5. The flux of the triangles gives psi-d and psi-q at each current. It is corrected for the configured dead time and for the turn of the rotor that the torque left.

The saturation currents Iq, Ik, Id, Ix and Ixx are fitted to those points as Standstill Saturation fits them. The fit also takes Lq0 and Ld0, the inductances at zero current, from the points. The motor detection measures them with short pulses at low current, where they can differ enough to turn terms of the model off. Apply writes them with the saturation currents, and scales the current controller Kp with them so that its time constant stays. It leaves the use of the model for the current controller Kp as it is.

Apply turns MTPA on when, with the measured model, it gives at least 1 % more torque than the same current on the q axis, up to the measured current. Only negative d current counts, as the rays measure no positive one. Otherwise MTPA stays as it is.

### LC-HFI

1. Scans the rotor with voltage pulses to find the saliency and the magnet pole.
2. Pulls the rotor to known angles with current and scans again.
3. Reverses the q current faster than the rotor can follow, at several currents, and measures how load turns the axis of largest response.
