# Saturation Detection

Measures what LC-HFI and the saturated flux observer need, with the motor free to turn and nothing on the shaft, and plots the saturation that it found.

Detect the motor first: both calibrations start from its resistance, inductance and flux linkage, and use up to the motor current limit. The motor must be off and at rest, and on a dual controller the other motor as well.

## Flux Observer

Holds the rotor on phase A at two currents for the resistance and the voltage that the dead time takes, finds the axes of the rotor and ramps the q current up and back in both directions. The flux that the ramps build gives the secant of Lq at 30 % and 70 % of the current, and from those the saturation model of the observer.

**Flux Q** plots the measured q flux over the q current with the model of the measurement and the one in the configuration, **Lq** the same as the secant inductance. Apply writes the resistance, Ki for the same current loop bandwidth, the dead time, Lq at low current and its drop, and selects the saturated flux observer.

## LC-HFI

Scans the rotor with voltage pulses to find the saliency and the magnet pole, pulls the rotor to known angles with current and scans again, then reverses the q current faster than the rotor can follow at several currents and measures how load turns the axis of largest response. It takes about 15 seconds, longer on a motor with little saliency.

**Cross Response** plots what a carrier on the pole draws across itself under load, with the fit that LC-HFI uses to take it out of the angle, **Saliency** what is left of the saliency there. Apply writes the profile and selects LC-HFI as the sensor mode.

## Safety

The firmware keeps the protection of the bridge while the package drives it: faults, the kill switch, the current and voltage limits, a late interrupt or a stopped package all end the drive. The calibration also stops within a second when VESC Tool stops answering, and with Stop.

It needs firmware with the raw drive of the bridge for packages.
