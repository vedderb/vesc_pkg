# MTPA and Saturation

Measures the torque at fixed current amplitudes over a range of current angles, to find the angle of maximum torque per amp (MTPA) and the saturation of the motor. On salient motors that saturate, the best angle at high current is usually smaller than the one the firmware calculates from the flux linkage and Ld - Lq. Requires firmware 8.00 or later.

The motor spins freely and needs no torque sensor or locked rotor. It uses the sensor mode in the motor configuration, so an encoder can be used. The package ramps up to the set speed over 3 s and waits until it has settled, then keeps the speed within 10 % of it with pulses of positive and negative torque at the same current angle, and measures each pulse after the current has settled. The torque only reverses when the speed predicted from the last pulse leaves that band, with a 50 ms ramp, as reversing it every pulse shakes the motor.

* **Torque from the voltages:** at constant currents vq = R * iq + w * psi_d and vd = R * id - w * psi_q. With opposite iq in the positive and negative pulses the resistance and dead time voltages cancel, which gives the fluxes psi_d and psi_q and the electromagnetic torque 1.5 * pole pairs * (psi_d * iq - psi_q * id).
* **Torque from the acceleration:** the slope of the speed over each pulse is the torque over the inertia. Half the difference between the positive and negative pulses cancels the friction. It is relative, as the inertia is unknown, but includes the iron losses.

The angle is from the q axis towards negative id, so 0 is pure q axis current. The plots use the measured current angle and amplitude, as the currents can differ from the commands, e.g. without back-EMF decoupling in the current controller, where the integrator lags behind the back-EMF while the speed changes. The CSV has the commanded values together with the measured id and iq.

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
* **Copy CSV:** copies all points to the clipboard.

The plots:

* **Torque:** torque against the current angle for each current, from the voltages and, scaled, from the acceleration. The vertical lines are the angles of the firmware MTPA.
* **MTPA Angle:** the measured angle of maximum torque against the current, next to the firmware MTPA. The angle is the maximum of a least-squares parabola through the points within 10 degrees of the highest torque.
* **Flux D / Flux Q:** the flux on each axis against the current on that axis, next to the lines from the inductances in the configuration. Saturation shows as the distance from them.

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
