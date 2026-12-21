# Saturation Detection

Measures what LC-HFI, the saturated flux observer and the saturation model need, and plots the saturation that it found. The motor stays on the bench with nothing on the shaft.

## Getting Started

You need:

* Firmware with the raw drive of the bridge for packages.
* A detected motor. The calibrations start from its resistance, inductance and flux linkage.
* The rotor free to turn, with nothing on the shaft.
* The motor off and at rest, and on a dual controller the other motor as well.

Pick a calibration, press its button, look at the plots and press Apply. Each calibration uses up to the motor current limit.

| Calibration | Time | Apply writes |
|---|---|---|
| Flux Observer | about 2 s | The resistance, Ki, the dead time, Lq at low current and its drop, and selects the saturated flux observer |
| Saturation Model | about 3 s | Lq0, Ld0 and the saturation currents, scales Kp with the inductances, and uses the model for the observer, MTPA and the decoupling |
| LC-HFI | about 15 s | The cross response profile, and selects LC-HFI as the sensor mode |

LC-HFI takes longer on a motor with little saliency.

## Plots

* **Flux Q:** the measured q axis flux over the q current, with the model of the measurement and the one in the configuration.
* **Lq:** the same as the secant inductance, flux over current.
* **Flux D:** the d axis flux of each ray of the Saturation Model, with both models.
* **Cross Response:** what an LC-HFI carrier on the pole draws across itself under load, with the fit that LC-HFI uses to take it out of the angle.
* **Saliency:** the saliency that is left on the pole under load.

After the Saturation Model a table compares the measured saturation currents with the configured ones, and gives the largest flux error of each model at the measured points.

## When It Stops

The status line says why. The common cases:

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

### LC-HFI

1. Scans the rotor with voltage pulses to find the saliency and the magnet pole.
2. Pulls the rotor to known angles with current and scans again.
3. Reverses the q current faster than the rotor can follow, at several currents, and measures how load turns the axis of largest response.
