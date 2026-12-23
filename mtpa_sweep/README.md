# MTPA and Saturation

**Not up to date:** this package lags behind the other packages and the firmware. It still reads and writes the old saturation parameters foc_sat_iq, foc_sat_ik and foc_sat_id, which the firmware has replaced, so it needs to be brought up to date before it is used again.

Measures the torque at fixed current amplitudes over a range of current angles, to find the angle of maximum torque per amp (MTPA) and the saturation of the motor. On salient motors that saturate, the best angle at high current is usually smaller than the one the firmware calculates from the flux linkage and Ld - Lq. Requires firmware 8.00 or later.

The motor spins freely and needs no torque sensor or locked rotor. It uses the sensor mode in the motor configuration, and with an encoder or Hall sensors it raises the sensorless ERPM above the speed for the run, so that the sensor is used throughout. The speed of each pulse is the change of the position over its time, the encoder angle times the encoder ratio with an encoder and else the electrical angle, as with an encoder the speed estimate jumped at high current. That needs the angle division of position control at 1. The package ramps up to the set speed over 3 s and waits until it has settled, then keeps the speed within 10 % of it with pulses of positive and negative torque at the same current angle, and measures each pulse after the current has settled. The torque only reverses when the speed predicted from the last pulse leaves that band, with a 50 ms ramp, as reversing it every pulse shakes the motor.

* **Torque from the voltages:** at constant currents vq = R * iq + w * psi_d and vd = R * id - w * psi_q. With opposite iq in the positive and negative pulses the resistance and dead time voltages cancel, which gives the fluxes psi_d and psi_q and the electromagnetic torque 1.5 * pole pairs * (psi_d * iq - psi_q * id). The voltages are those that the control loop sets, as the ones that the firmware reports for the observer are filtered below 10000 ERPM, which turns them by up to 3 degrees and moves a part of psi_d into psi_q.
* **Torque from the acceleration:** the slope of the speed over each pulse is the torque over the inertia. Half the difference between the positive and negative pulses cancels the friction. It is relative, as the inertia is unknown, but includes the iron losses.

The angle is from the q axis towards negative id, so 0 is pure q axis current.

The fluxes need a position sensor. Sensorless, the observer turns its frame so that the flux less its inductance times the current lies on the d axis, so in that frame psi_q is the inductance of the observer times iq, whatever the motor does: the flux plots then show the observer and not the motor. The torque is the cross product of flux and current, which does not depend on the frame, so the torque and the MTPA angle are also right sensorless, in the frame that the firmware controls the current in. The plots use the measured current angle and amplitude, as the currents can differ from the commands, e.g. without back-EMF decoupling in the current controller, where the integrator lags behind the back-EMF while the speed changes. The CSV has the commanded values together with the measured id and iq.

## Usage

Run it with the motor free to spin, or with a load that only adds inertia. The speed should be high enough for the back-EMF to be well above the resistive voltage drop, and low enough that the modulation stays below the voltage limit at the test current (points at the voltage limit are left out of the plots and the MTPA search, and the UI says how many), as the 1-DOF control takes over at the voltage limit. Keep the angles somewhat below 90 degrees, as the positive and negative pulses are told apart by the sign of the measured q axis current.

### With a load motor or dyno

At high currents a free motor accelerates through the speed band within a pulse. **Speed Held By** selects what holds the speed instead:

* **Load VESC:** the motor is coupled to another motor with its own VESC on the same CAN bus, set with **Load CAN ID**. That VESC holds the speed in speed control, ramped up over 3 seconds, and is released at the end. It needs current limits for the full torque. If it spins in the wrong direction, invert its motor direction.
* **External Dyno:** a dyno holds the speed. Set it to the same speed as **Speed (ERPM)**, negative for the other direction, before starting. The package waits until the speed has settled and then measures.

Every pulse then reverses the torque at the same speed, so the pulses can be much longer, such as 200 ms, for less noise. The speed control must hold the speed through the torque reversals. The acceleration and the coasting flux linkage are not measured in these modes. Both motors heat much more than with short pulses.

## UI

* **MTPA Sweep:** sweeps the angle at the max current.
* **Saturation Map:** sweeps the angle at several currents up to the max current, and measures the flux linkage while coasting after the first one.
* **MTPA only:** with this option each current only measures the angles needed to find the maximum torque, which takes a few angles instead of all of them. It starts at the firmware MTPA angle for the first current and at the maximum of the previous current for the next ones, and steps towards higher torque until it drops. The flux plots then only cover the angles around the maximum.
* **Apply:** writes the fitted saturation model, see below, to the motor configuration and the controller, after a dialog that lists the parameters with the values now.
* **Copy CSV:** copies all points, and the fitted model, to the clipboard.

The plots, which apart from Torque are the ones of the Standstill Saturation package:

* **Torque:** torque against the current angle for each current, from the voltages and, scaled, from the acceleration, dashed. The dotted vertical lines are the angles of the firmware MTPA.
* **Flux Q:** the q axis flux against iq at a few levels of negative id, next to the line from Lq in the configuration. The measured points at the angle 0 are shown. Saturation shows as the distance from the dashed line, cross saturation as the distance between the lines.
* **Flux D:** the change of the d axis flux from the flux linkage of the fit against id at a few levels of iq, next to the line from Ld in the configuration, and the flux linkage while coasting.
* **Inductance:** the apparent q axis inductance, psi_q / iq, against iq at the levels of id, and the apparent d axis inductance against -id at the lowest level of iq, as the angles do not reach the d axis, next to Lq and Ld in the configuration.
* **MTPA Angle:** the measured angle of maximum torque at each current, the maximum of a least-squares parabola through the points within 10 degrees of the highest torque, and the angle of the highest torque on the map between the currents, next to the firmware MTPA and, after a fit, the angle the firmware MTPA would settle at with the model. Angles at the edge of the map are marked, as the maximum may be beyond it. The note gives the torque that the firmware angle loses on the map.
* **Observer:** along the currents that the firmware MTPA commands, the inductance that puts the observer angle on the rotor d axis, psi_q / iq, next to the one the firmware observer uses and the one of the model. The note gives the largest angle error of the firmware observer and of the model.
* **Model:** the apparent inductances of the map next to those of the fitted model, dashed.
* **Incremental:** along the currents that the firmware MTPA commands, the incremental inductances of the map next to those of the model, dashed. The note gives the bandwidth of the current controllers on the map over the one they are tuned for, with the configuration as it is.

The map is the measured points of each angle along a ray at their mean measured angle, linear in the current and with a cubic spline across the angle. It only reaches the currents that each angle measured below the voltage limit, and the angles that were measured.

## Saturation Model

After a saturation map with at least three currents, with an encoder or Hall sensors, the package fits the saturation model of firmware 8.00 to the points below the voltage limit, the same as the Standstill Saturation package:

```
Lq    = Lq0 / (1 + (sqrt(iq^2 + Ik^2) - Ik) / Iq + id / Ix)
Ld    = Ld0 / (1 + id / Id)
psi_q = Lq * iq
psi_d = psi_m + Ld * id - psi_q * (psi_q + Lq0 * iq) / (4 * Lq0 * Ix)
```

See the Standstill Saturation package for what each current does. At standstill only the change of the flux is measured, so Lq0 and Ld0 are held at the inductances at zero current. Here the points have the whole flux, so Lq0, Ld0 and the flux linkage psi_m are fitted as well: for a knee current Ik, 1 / Lq is linear in 1 / Lq0, 1 / (Iq * Lq0) and 1 / (Ix * Lq0), and for an Id, psi_d less the cross term of that Ix is linear in psi_m and Ld0. Ik is searched for up to 1.5 times the largest current and Id from off to where it doubles Ld at the largest measured negative id. Id is positive only, as positive id saturates the iron that the magnets already load: the points only have negative id, where noise on psi_d can bend the fit the other way. The weights turn the residuals into residuals of the flux. Ix is also fitted to psi_d alone, and the two values should agree. The points only have negative id, so Id is the curvature of psi_d there, which is less certain than from both sides at standstill.

The summary under the status gives the largest errors of the model at the points and Ix from psi_d alone. A table under it shows the parameters of the motor configuration that follow from the fit next to the configured ones: the motor inductance and its difference from Lq0 and Ld0, Kp with the time constant that the current controller has now, the flux linkage with the observer gain that the detection sets from it, and the saturation currents as Apply writes them, where off is 0. The resistance and Ki are not measured, as the resistance cancels between the positive and negative pulses.

Apply writes Lq0 and Ld0 as the motor inductance (Lq0 + Ld0) / 2 and Lq0 - Ld0, as the firmware takes them from those, and Kp with the time constant that the current controller has now. With firmware 8.00 or later it also writes the three saturation currents, the knee current, Id and Ix only when the d axis was measured, and the Observer, MTPA and Decoupling bits of the saturation compensation. The flux linkage, the Current Controller Kp bit and the other parameters stay as they are.

## Native Library

The native library in mtpa_lib provides these extensions, which main.lisp uses.

#### ext-mtpa-start

```clj
(ext-mtpa-start current erpm angle-start angle-end angle-step optPairs optPulseMs optSearch optHold)
```

Starts a sweep in the background and returns t, or nil if one is running already or the firmware is too old. current is the current amplitude in A, erpm the speed to hold, the angles are in degrees. optPairs is the number of positive and negative pulses averaged per angle (default 10) and optPulseMs the pulse length in milliseconds (default 20), of which the first quarter is not measured. When optHold is true a load motor holds the speed, every pulse reverses the torque and the acceleration is not measured. When optSearch is true it starts at angle-start and steps towards higher torque until the torque drops, between 0 and angle-end, instead of measuring all angles.

#### ext-mtpa-stop

```clj
(ext-mtpa-stop)
```

Stops a running sweep and releases the motor.

#### ext-mtpa-state

```clj
(ext-mtpa-state)
```

Returns (state . points), where points is the number of angles measured so far. The states are:

| State | Meaning |
|---|---|
| 0 | Idle |
| 1 | Starting |
| 2 | Running |
| 3 | Done |
| -1 | Stopped |
| -2 | Fault |
| -3 | Speed not reached or not held |
| -4 | Firmware too old |

#### ext-mtpa-result

```clj
(ext-mtpa-result index)
```

Returns the result at index as the list

```clj
(angle id iq psi-d psi-q torque acc duty-max rejected v-in-min v-in-max)
```

Where id and iq are the measured currents in A, psi-d and psi-q the fluxes in Wb, torque the torque from the voltages in Nm, acc the torque over the inertia in electrical rad/s^2 and duty-max the highest modulation during the pulses. Values of duty-max close to the maximum duty cycle mean that the speed is too high for that current. rejected is the number of pulses left out because their mean speed was outside twice the speed band, which means a bad speed estimate, and v-in-min and v-in-max are the range of the input voltage during the pulses.
