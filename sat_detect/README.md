# Saturation Detection

Measures what LC-HFI, the saturated flux observer and the saturation model need, with the motor free to turn and nothing on the shaft, and plots the saturation that it found.

Detect the motor first: the calibrations start from its resistance, inductance and flux linkage, and use up to the motor current limit. The motor must be off and at rest, and on a dual controller the other motor as well.

## Flux Observer

Holds the rotor on phase A at three currents for the resistance and the voltage that the dead time takes. That voltage is less at low current, as the switch nodes swing slower, and with only two currents its rise would read as resistance. On hardware with phase filters it also takes the resistance from the voltage at the phases, which leaves out the bridge as the motor detection does. Apply writes that one when the phase filters are enabled, as the observer then takes the voltage at the phases at low speed, and otherwise the one with the bridge. Then it finds the axes of the rotor and ramps the q current up and back in both directions. The flux that the ramps build gives the secant of Lq at 30 % and 70 % of the current, and from those the saturation model of the observer.

**Flux Q** plots the measured q flux over the q current with the model of the measurement and the one in the configuration, **Lq** the same as the secant inductance. Apply writes the resistance, Ki for the same current loop bandwidth, the dead time, Lq at low current and its drop, and selects the saturated flux observer.

## Saturation Model

Aligns the rotor on phase A and drives triangles of current along three rays, on the q axis, at 45° and on the negative d axis, up to 85 % of the current and 60 % of it on the d axis, with ramps as fast as the voltage allows and at least 8 PWM periods long. The negative polarity mirrors the ray at the d axis, so the torque turns around with it and the rotor comes back to where it started. The flux of the triangles, with the configured dead time and the turn of the rotor that their torque left corrected, gives psi-d and psi-q at each current. It takes about 3 seconds.

The fit takes Lq0 and Ld0, the inductances at zero current, from the points as well, as the motor detection measures them with short pulses at low current, where they can differ enough to turn terms of the model off. Apply writes them with the saturation parameters, and scales the current controller Kp with them, so that its time constant stays.

A light rotor turns too far for that correction. The calibration then stops when the rotor turned more than 10° electrical during a ray, or more than 3° beyond what the current turned it, as by cogging. Lock the rotor, or lower the motor current.

The ramps draw the energy of the winding from the input and return it, which on a lab supply swings the input voltage by several percent at high current. The calibration lets it swing within the input voltage limits of the configuration.

The saturation currents Iq, Ik, Id, Ix and Ixx are fitted to those points as Standstill Saturation fits them, with Lq0 and Ld0 of the configuration. The table compares them with the configured ones, and the largest flux error of both models at the points. **Flux Q**, **Lq** and **Flux D** plot the points of each ray with the measured and the configured model. Apply writes the saturation currents and uses the model for the observer, MTPA and the decoupling, and leaves its use for the current controller Kp as it is.

## LC-HFI

Scans the rotor with voltage pulses to find the saliency and the magnet pole, pulls the rotor to known angles with current and scans again, then reverses the q current faster than the rotor can follow at several currents and measures how load turns the axis of largest response. It takes about 15 seconds, longer on a motor with little saliency.

**Cross Response** plots what a carrier on the pole draws across itself under load, with the fit that LC-HFI uses to take it out of the angle, **Saliency** what is left of the saliency there. Apply writes the profile and selects LC-HFI as the sensor mode.

## Safety

The firmware keeps the protection of the bridge while the package drives it: faults, the kill switch, the current and voltage limits, a late interrupt or a stopped package all end the drive. The calibration also stops within a second when VESC Tool stops answering, and with Stop.

It needs firmware with the raw drive of the bridge for packages.
