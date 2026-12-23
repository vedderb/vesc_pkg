# Standstill Saturation

Measures the flux linkage map of the motor at standstill: the d and q axis flux at any combination of id and iq up to the full motor current, with saturation and cross saturation. It needs no load motor, dyno or torque sensor.

From the map it shows how the motor saturates, where its maximum torque per amp (MTPA) angle is, and how far off the inductance of the firmware observer is. It fits the saturation model of the firmware to the map, and Apply writes it.

## Getting Started

You need:

* Firmware with the raw drive of the bridge for packages.
* A detected motor. The inductances and the flux linkage come from the motor configuration.
* The rotor free to turn a little, as current aligns it before each run. It may be loaded or braked. With Locked rotor it is aligned once and then locked instead.
* The motor off and at rest, and on a dual controller the other motor off as well.

Then:

1. Set **Current** to the highest current the motor will run at.
2. Set **D current** to the negative d axis current that MTPA or field weakening needs at that current, about 0.5 to 0.7 of it. Negative d axis current works against the magnets, so stay within what the motor is rated for.
3. Leave the other settings at their defaults for a first run.
4. Press **Start**. One run takes about 1.5 s, so the default 7 angles and 5 repeats take about a minute.
5. Check the status, the Result section and the plots, then press **Apply**.

You get:

* The motor resistance, inductance, inductance difference, Kp and Ki, next to the configured ones.
* The saturation model of the firmware fitted to the map, for the observer, MTPA and the decoupling of the current controllers.
* Plots of the flux, the inductances, the best MTPA angle and what the firmware loses against it, the observer angle error and the incremental inductances.
* All of it as CSV.

## Layout

The plot is on the left in landscape and on top in portrait, with the settings and the result in a panel beside or below it that scrolls. Start, Continue and Stop sit above the plot with the status, and chips above the plot pick the plot. The copy button beside the chips copies the plot as an image, in VESC Tool versions that can put an image on the clipboard and not on Android, where Qt cannot. **What the settings do** shows the help of each setting.

## Settings

* **Current:** the peak current of the triangles. Each run also stays within 85 % of the motor current limits, as the current can run ahead of the ramps where the iron saturates. The controller, the motor and the supply must deliver it for a few milliseconds.
* **D current:** the largest d axis current, in both directions. The map and the MTPA angle only reach the negative d axis current that was measured. 0 measures only the q axis, and the motion correction then has only the q axis too.
* **Angles:** the number of current angles from the q axis to the negative d axis, evenly spaced. More resolve the map better and take longer. The angle is from the q axis towards negative id, so 0 is pure q axis current.
* **Ramp:** the shortest time of each ramp from zero to the peak. 0, the default, ramps as fast as the voltage allows. Keep it short, see Rotor Motion below.
* **Align current:** the current that turns the rotor to a known angle before each run. It must overcome friction and cogging.
* **Repeats:** the runs at each angle that are averaged. Each is at another rotor position and aligned from the other side, see Repeats and Triangle Order below.
* **Measure resistance:** measures the resistance first and uses it in place of the configured one, see Resistance below.
* **Triangle order:** positive first, negative first, or alternating with each repeat, which is the default.
* **Locked rotor:** aligns the rotor once and waits for it to be locked, see Locked Rotor below.

## Good Results

### Rotor Motion

The torque of each run turns the rotor a little. The package measures that and corrects for it, but less well the more it turns. In a simulation the error after the correction was:

| Turn, electrical | Error |
|---|---|
| 6° | about 1 % |
| 20° | about 4 % |
| 30° | about 10 % |

The turn grows with the square of the ramp time and falls with the inertia. The UI shows how far the rotor turned. A light rotor at high current can turn too far for any correction. Shorter ramps, less current, a braked or loaded rotor, or Locked rotor help. When the rotor turned more than 30° electrical, Apply writes only the resistance and Ki.

### Resistance

The flux is the integral of v - R * i, so an error in R goes straight into it, most of all at low current. In the simulation a resistance 10 % off moved the inductance at zero current by 6 to 10 %, and 2 % off by 1 to 2 %. Measure resistance uses the resistance of the motor as it is now, warm or cold.

### Repeats and Triangle Order

* **Rotor position:** each repeat aligns the rotor at another position, which averages the slots, the cogging and the differences between the phases. 4 repeats or more cancel nearly all of that, see Rotor Positions below.
* **Friction:** each repeat also comes to the alignment from the other side. An even number of repeats cancels the friction. With an odd number one part in their number is left.
* **Triangle order:** on a rotor that turns a lot, the order of the triangles matters. On the q axis both polarities should give the same d axis flux. On a rotor that turned 18 to 33° electrical they differed by up to 2.4 mWb, and the difference followed the order rather than the current, as the motion correction is only approximate at that much motion. That moved the MTPA angle at 440 A from 1° with the positive triangles first to 15° with the negative ones first, and it was 14° from the mean of both. Alternating the order with each repeat cancels that with an even number of repeats.

The CSV has the difference between the polarities on the q axis in each repeat, to see whether it follows the order, the side or the rotor position. With a fixed order the side still alternates.

### Locked Rotor

For a rotor that turns too far, or to measure without the motion correction:

1. Turn on Locked rotor and press **Start**. The rotor is aligned once at the first position while it is still free, and held there with the align current for up to 60 s.
2. Lock the rotor without turning it. Any turn while locking turns the axes of every run, which mixes psi_q into psi_d.
3. Press **Continue**. Every repeat runs at that position.

The rotor does not turn during the runs, so there is no motion correction, and the ramps can be longer, which fills the bins and stays off the voltage limit. The repeats then average only the noise and not the rotor position, so whatever error that position has stays in the map. The swing at the end of each alignment shows how firmly the rotor is locked.

## Buttons

* **Start:** runs the measurement. With Locked rotor it becomes Continue once the rotor is aligned, to press when it is locked.
* **Stop:** stops the measurement and releases the motor.
* **Apply:** writes the measured motor configuration parameters and the fitted model to the controller, after a sheet that lists them with the values now, see Motor Configuration below.
* **Reload:** reads the motor configuration from the controller again and updates the table and the plots, as when VESC Tool reads it. The fit stays as it is.
* **Fit again:** fits the model again, after the flux linkage or, when they were not measured, the inductances in the motor configuration changed. The fit runs after each measurement, with a progress bar, and takes about half a second on a desktop.
* **Copy CSV:** copies everything to the clipboard:
  * all points, also without the motion correction as raw_psi_d and raw_psi_q
  * the information of each angle, the triangle order, whether the rotor was locked, and k_motion, the fitted scale of the motion correction, which rotor motion toward the current makes positive
  * the motor configuration parameters and the fitted model as the configuration holds it
  * the map on a grid
  * the difference of psi_d on the q axis between the polarities in each repeat, with its rotor position in electrical degrees, order and side, in columns by the current of the bins
  * the first run on the q axis sample by sample: the current reference, the measured current along and across it, the flux along it without any correction, the modelled displacement and the q axis flux that the motion correction takes for it

## Plots

The note of each plot is below it.

* **Flux Q:** the q axis flux against iq at a few levels of negative id, and dotted at the same levels of positive id, next to the line from the configured Lq. Saturation shows as the distance from the dashed line, cross saturation as the distance between the lines. The points at id = 0 show both polarities.
* **Flux D:** the change of the d axis flux from the magnet flux against id at a few levels of iq, next to the line from the configured Ld.
* **Inductance:** the apparent inductances, psi_q / iq against iq at the levels of id, and psi_d / id on the d axis for both polarities, next to the configured Lq and Ld.
* **MTPA Angle:** the angle of the highest torque at each current from the map, next to the firmware MTPA and, after a fit, the angle where the firmware settles with the fitted model. The shaded band holds the angles within 0.3 % of the best torque, which are all about as good. Angles at the edge of the measured range are marked, as the maximum may be beyond it. The note gives the largest loss of the firmware angle.
* **MTPA Error:** what the firmware MTPA angle, and after a fit the fitted model, lose against the best angle of the map: the torque at the same current, solid, and the copper loss for the same torque, dashed.
* **Observer:** along the currents that the firmware MTPA commands, the inductance that puts the observer angle on the rotor d axis, psi_q / iq, next to the one that the firmware observer uses and the one of the fitted model. The note gives the largest angle error of each.
* **Observer Error:** along the same currents, the angle error of the observer that follows from the map: without the saturation model, with the inductance between Ld and Lq by the angle of the current, and with the fitted model.
* **Model:** the apparent inductances of the map next to those of the fitted model, dashed.
* **Incremental:** along the MTPA currents, the incremental inductances of the map, the change of the flux with the current, next to those of the fitted model, dashed. The current controllers and HFI see these. The note gives the bandwidth of the current controllers on the map over the one they are tuned for, where 1 is as tuned.

How the plots are computed is under Analysis below.

## Motor Configuration

After a run the Result section shows the measured motor configuration parameters next to the configured ones:

* **Motor Resistance:** when Measure resistance is on. The note gives the voltage over the current at the larger current, as the detection would measure it, and the voltage of the dead time that makes the difference.
* **Motor Inductance and Inductance Difference:** (Ld + Lq) / 2 and Lq - Ld at zero current, as in the configuration. The motor detection measures them with short voltage pulses at a higher frequency, where eddy currents in the iron can make them lower than here.
* **Current KP and KI:** L / tau and R / tau, as the detection sets them, with the time constant tau that the current controller has now, the configured L over Kp.
* **Flux Linkage and Observer Gain:** not measured. At standstill the magnets induce no voltage, so the map only has the change of the flux with the current.
* **Saturation model:** the parameters of the fitted model, as Apply writes them. A current of 0 is off, and an inductance of 0 is that of the motor inductance.

Apply writes only what was measured:

* The resistance, only when it was measured.
* The inductances and Kp, only when both axes were. Kp and Ki keep the time constant of the current controller.
* The saturation model, or only Lq0, the floor and Iq when the d axis was not measured, and the Observer, MTPA and Decoupling bits of the saturation compensation.

The Current Controller Kp bit, the flux linkage, the MTPA mode and the other parameters stay as they are. When the rotor turned more than 30° electrical, Apply writes only the resistance and Ki, as the motion correction is then too far off for the q axis and can even put Lq below Ld.

The pole pairs need rotation and are not measured. The fitted model has its own Lq0 and Ld0, the best fit over all currents. The motor inductance and its difference that Apply writes are those at zero current, which Kp is tuned for, and with gain scheduling Kp stays below them.

## Saturation Model

The fitted model is the saturation model of the motor configuration. The bits of the saturation compensation select what uses it: the observer, MTPA, the cross terms of the current controller decoupling, and Kp of the current controllers.

The observer and MTPA only need Lq, the apparent q axis inductance psi_q / iq, and psi_d. With Lq as its inductance the observer angle is on the rotor d axis, and the flux linkage that it sees is psi_d - Lq * id. The torque is 1.5 * pole pairs * iq * (psi_d - Lq * id).

```
Lq    = Lq0 * (f + (1 - f) / r)
r     = sqrt(a^2 + 3 * (1 + id / Iqx)^2 * (iq / Iq)^2)
a     = 1 + id / Ix ± (id / Ixx)^2
Ld    = Ld0 / (1 + id / Id ± (id / Idd)^2)
psi_q = Lq * iq
psi_d = psi_m + Ld * id - psi_x
```

* **Lq0 and Ld0:** the inductances of the model at zero current, the best fit over all currents. 0 takes them from the motor inductance and its difference.
* **Floor f:** the part of Lq0 that does not saturate, as the leakage of the slots and the end windings runs mostly in air.
* **Iq:** the saturation of the q axis. At id = 0 the part of Lq above the floor halves at |iq| = Iq, and at high current 1 / Lq of that part grows linearly with |iq|.
* **Iqx:** how id moves the q current where Lq saturates.
* **Ix and Ixx:** the cross saturation, how id changes Lq, linearly and with id^2. The sign of Ixx is that of its term, so Lq can fall with id of either sign.
* **Id and Idd:** the saturation of the d axis around the magnet flux, linearly and with id^2, the sign of Idd as for Ixx.

psi_x, the drop of psi_d with iq, is minus the change with id of the co-energy of the q axis, Lq0 * (f / 2 + (1 - f) / (r + a)) * iq^2. The flux is then reciprocal, d psi_d / d iq = d psi_q / d id, also in the incremental inductances that the firmware takes from the model.

Each current is 0 when off. The firmware limits a and the denominator of Ld to 0.3, and the fit keeps them above 0.35 out to 1.5 times the measured current. Each control cycle the model takes a square root and a division.

### MTPA in the Firmware

MTPA needs no table. The maximum torque along the current circle is where

```
(Lq - Ldd) * iq^2 + (Ld - Lqq) * id^2 + 2 * Ldq * id * iq + (lambda - psi_x) * id = 0
```

with the apparent inductances Lq and Ld, the incremental ones Ldd, Lqq and Ldq, and the drop psi_x of psi_d with iq. Without saturation that is the usual MTPA formula. The firmware solves it for id at the total current i every control cycle, with iq^2 = i^2 - id^2:

```
id      = -2 * a * i^2 / (lambda' + sqrt(lambda'^2 + 4 * a * (a + b) * i^2))
a       = Lq - Ldd
b       = Lqq - Ld
lambda' = lambda - psi_x + 2 * Ldq * iq
```

from the model at the measured id and iq and the configured flux linkage. Through the measured currents that settles on the maximum torque of the model within a few cycles.

* It limits id to 0.9 of the current, 64°, as beyond the measured currents the model can ask for nearly all of the current on the d axis.
* Lq - Ld of the model alone would not do, as the incremental inductances fall faster with saturation than the apparent ones. On a motor that saturates strongly that lost 3.6 % of the torque.
* With the model MTPA also runs when Lq and Ld are equal at zero current. When Lq has saturated below Ld it gives positive id, which is then correct.

The package shows the angle where it settles, and the torque that it loses on the map.

### Fit Summary

The summary under the status gives:

* Lq0 and Ld0 of the model against the inductances at zero current.
* The largest errors of the model at the measured points with id <= 0, the side that the firmware runs on, in bins with all runs. The model is fitted to those.
* How much torque the firmware MTPA with the model loses on the map, and the observer angle error with the inductance of the model along that MTPA path.
* How close the incremental inductances of the model are to those of the map along that path.
* The bandwidth of the current controllers on the map with Kp of each axis from the incremental inductances of the model, next to that with the same Kp for both axes. That is the Current Controller Kp bit of the saturation compensation, which Apply does not change.

## How It Works

### Measurement

Each run is at one angle and one rotor position:

1. Current aligns the rotor and holds it for 1 s.
2. The current is held at zero for 30 control cycles, so that what the align current left decays.
3. Four triangles of current at the angle, with 8 control cycles at zero before and after them.
4. The package waits up to 0.75 s for the rotor to come to rest.

#### Alignment

Current at a fixed angle turns the d axis of the rotor there and holds it. It is ramped down only right before the triangles, so that cogging has no time to turn the rotor away.

The rotor follows the current like a mass on a spring with hardly any damping, as the current controller cancels the voltage that its motion induces. So the current and its angle start and stop smoothly, as a step would set the rotor swinging. Whatever swing is left turns the axes of the run by its angle, which mixes psi_q into psi_d. It is measured over the last 0.3 s of each hold, from the voltage across the current.

#### Rotor Positions

Each repeat aligns at another angle. The slots, the cogging and the differences between the phases make the map depend on the rotor position, most of all as its 1st, 2nd, 6th and 12th harmonic. Positions evenly over a turn cancel all four, unless the number of repeats divides 6 or 12. For those numbers the positions are chosen to cancel the 6th and 12th first:

| Repeats | What is left |
|---|---|
| 1 | all of it |
| 2 | 0.64 of the 1st, 0.17 of the 2nd, half of the 6th and 12th |
| 3 | about a quarter of the 1st and 2nd |
| 4 or 6 | under a tenth of the 1st |
| 5, 7 or more | nothing |

#### Friction

Friction holds the rotor behind the current by an angle that is the same each time the rotor comes from the same side. So the current comes to each angle turning the last 30° toward one side, and the repeats alternate the side. The lag then cancels with an even number of repeats. Each run at an angle aligns again from the same side, which turns the rotor back and forth by 30°.

#### Current Triangles

The current ramps at a fixed angle in four triangles: positive, negative, negative and positive, or negative, positive, positive and negative. The integral of the current and its first moment are zero, so the torque leaves the rotor near where it started. Each ramp from zero to the peak is as short as the voltage allows at the configured inductance, and at least the Ramp time and 8 control cycles.

The positive triangles measure the quadrant of negative id and positive iq, and the negative ones the quadrant of positive id and negative iq, which mirrors to positive iq. That covers the half plane of positive iq, which by symmetry is the whole map.

#### Current Controller

The package drives the bridge itself through the raw drive of the firmware, with its own current controller. Every control cycle it sets the voltage that moves the current to the next step of the ramp. The inductance for that is the configured one, scaled by the one that the ramp measures, as it falls with saturation. It also takes out half of what the current is off. So the current reaches the peak in every run, where the current controller of the firmware lagged the ramp by its time constant.

As the package drives the bridge itself, the sensor mode, HFI and the direction inversion of the configuration do not matter, and the configuration is left as it is.

#### Flux From the Voltage

The flux linkage is the integral of v - R * i along the current and across it, every control cycle, with the voltage that the raw drive applied. That gives the flux against the current along the whole ramp, without differentiating.

* The flux across the current is the cross saturation, such as the drop of psi_d with iq.
* The flux over the current is the apparent inductance, which the MTPA equations and the observer use.

#### Dead Time

The dead time of the bridge takes a voltage with the sign of each phase current. The current controller adds it, and the integral takes it out again, from the configured dead time at the measured current. Its sign turns over one step of the ramps, as the ripple turns the current near zero. At the reference instead, which the current lags or leads, its error turned sign where the triangles meet at zero and left an offset in psi_d. What the dead time differs from the configured one by is odd in the current and cancels between the triangles.

#### Error Cancellation

* A line from zero at the start to the value at the end, where the current is back at zero, is taken off the flux. That removes constant offsets.
* The errors that are odd in the current, from the resistance and the dead time, cancel between the two triangles of each polarity.
* A timing error between the voltage and the current shifts rising and falling current in opposite directions, so the result is their mean.

#### Bins

Each sample goes into one of 16 bins of the current, by polarity and by rising or falling current.

* A fast ramp steps over bins in one control cycle. Those bins get the sample interpolated to their middle current between the two samples. That lies on the straight line between them, below a flux that bends with saturation: in a simulation of a motor that saturated above 250 A, with steps of 21 A, by up to 0.25 %. Without it those bins had fewer runs, and on that motor the inductance at zero current came out 20 % high.
* A bin within half a step of the peak is left out, as the current crosses it only where it turns, in some triangles and not in others. In the simulation its flux was off by up to two thirds.

#### Cross Current

The current controller does not keep the current exactly on the angle, and the turn of the rotor turns the current in the frame of the rotor. The current across it is real and moves the flux like any other, so each point has the measured current vector. The map moves the flux of each point back to the angle of its ray, along the slope of the flux between the neighbouring rays at the same current.

* The slope is over the angles that the neighbours were measured at, as they are turned too. On a rotor that turned 26 to 36° electrical the points were up to 17° from their ray at the top, and the spacing of the rays gave half the move there.
* A neighbour that stops at a lower current, as at the voltage limit, is extended from its last two bins. Without that the top bins kept the flux of the angle they were measured at, and the MTPA angle rose by 3° at the top of the map. In the fit the points of the q axis count as id <= 0 also where the cross current puts them at a little positive id.

#### Motion Correction

When the rotor turns, the magnet flux adds psi_m * sin(angle) to the q axis flux and psi_m * (cos(angle) - 1) to the d axis flux. The rotor turns furthest during the middle two triangles, so the polarities differ.

The library integrates the torque twice, from the measured current and flux. That gives the shape of the turn but not its scale, as the inertia is not known. On the q axis the true flux is odd in the current, so the scale is fitted to what the polarities differ by there, over the bins of each run, as the motion turns around with the order of the triangles. The correction is then applied to all angles.

#### Resistance Measurement

Measure resistance uses the measurement of the motor detection, the voltage at a DC current, at two currents: the larger of the align current and half of the current, within the motor current limit, and half of that. The slope between them is the resistance. The dead time adds a voltage that does not grow with the current, which the voltage over the current at one current, as the detection measures it, includes. When the measurement fails, by a fault or as the voltage does not grow with the current, nothing is run.

### Analysis

#### Map

Between the angles the map is interpolated along the measured rays, linearly in the current and with a cubic spline across the angle. It only reaches the currents that each angle measured.

#### MTPA Angle

The torque is 1.5 * pole pairs * (psi_d * iq - psi_q * id), with psi_d from the configured flux linkage plus the measured change. The search reaches positive id too, where a saturated Lq has fallen below Ld.

* The maximum is flat at high current, so the curve and the losses use only bins with at least 3 runs. A single noisy bin at the top of the map moved it by 15° on one motor.
* Where the band within 0.3 % of the best torque is wide, a small flux error in one bin moves the best angle by degrees.
* Angles at the edge of the measured range are left out of the losses.

#### MTPA Error

The copper loss for the same torque follows from the current where the best angle gives that torque, as the copper loss grows with the square of the current. That current is from the slope of the best torque with the current, from a cubic through zero fitted to it, as from one current to the next it follows the noise of the bins. Near the maximum a small torque loss costs about twice as much in copper loss. Only the currents where the maximum is within the map count, with the bins with at least 3 runs.

#### Observer

The inductance that the firmware observer uses is the q axis inductance of the saturation model when it is configured, and otherwise the one between Ld and Lq with the angle of the current. Observer Error takes that one from the Lq0 and Ld0 that Apply writes. The flux linkage is the configured one.

#### Incremental Inductances

* Lqq = d psi_q / d iq and Ldd = d psi_d / d id set the response of the current on each axis.
* Ldq = d psi_q / d id, from cross saturation, couples the axes and turns the axis that HFI finds away from the d axis.

With saturation they fall faster than the apparent ones. The map values are central differences over about one bin. Kp is tuned for the motor inductance, so the bandwidth of an axis is that inductance over the incremental one of the axis. With the Current Controller Kp bit of the saturation compensation it is the inductance that the firmware sets Kp for over it.

#### Inductances at Zero Current

Each is the slope at zero of a cubic through zero, fitted to the flux on its axis for both polarities up to 30 % of the largest current. The even term takes up the asymmetry of the d axis, where positive id saturates the iron that the magnets already load. In the simulation that was within 0.5 % of the true value with the exact resistance.

#### Model Fit

The fit is least squares of psi_d and psi_q at the points with id <= 0 by Levenberg-Marquardt, from three starts. It runs a part at a time, so the UI stays responsive. The flux linkage only scales it, and the configured inductances count only when those at zero current were not measured, so it does not run again when the configuration changes. Bins that not every run of their angle and polarity filled are left out. A run fills a bin when both of its triangles of that polarity cross it, rising and falling. The flux differs between the runs, with the position and the motion of the rotor, so their average jumps, and the false slope there held the d axis inductance of the whole model at down to 40 % of the measured one on one motor.

Constraints keep the model safe where the firmware uses it:

* With gain scheduling, Kp of each axis follows the incremental inductance of the model. Along each measured ray that stays below 1.1 times the slope of the measured flux plus twice its standard error, which comes from the noise between neighbouring bins, as a higher Kp than the motor has can make the current controllers unstable.
* Out to 1.5 times the measured current, with id from -1.5 to 0.5 times it, the denominators stay above 0.35, the incremental inductances above 3 % of Ld0 and 2 % of Lq0 and the inductance matrix positive definite, so the observer, MTPA and the current controllers never see a flux that turns back. A finer grid checks that at the end, and the fit runs again with the points that fail.
* Lq0 stays within 0.3 to 3 times the inductance at zero current, Ld0 within 0.3 to 6 times, and the floor below 80 %.

Without the d axis only Lq0, the floor and Iq are fitted.

On 85 simulated motors, from hub motors to the traction motors of cars, measured as this package does, the flux of the model was within 0.07 % of the flux linkage RMS in the median and 4 % on the worst. On the traction motors the firmware MTPA with it lost up to 1 % of the torque against the best angle of the map, or needed up to 2.6 % more copper loss for the same torque, and about 0.1 % in the median.

## Native Library

The native library in sat_lib provides these extensions, which main.lisp uses.

#### ext-sat-start

```clj
(ext-sat-start current current-d optAngles optRampMs optAlignCurrent optRepeats optDeadTimeUs optRes optOrder optLocked)
```

Starts a measurement in the background and returns t, or nil if one is running already. current is the largest current and current-d the largest d axis current in A. optAngles is the number of angles from the q axis to the negative d axis, 1 to 10 (default 7), optRampMs the shortest time of each ramp in milliseconds, where 0 ramps as fast as the voltage allows (default 0), optAlignCurrent the current that aligns the rotor (default a quarter of the larger current), optRepeats the number of runs at each angle, each at another rotor position and from alternating sides (default 5), optDeadTimeUs the dead time of the bridge in microseconds, as foc_dt_us in the configuration (default 0), optRes the resistance in ohm for the integral, or 0 for the one in the configuration (default 0), optOrder 1 for the triangles positive first, -1 negative first and 0 alternating between the repeats (default 0), and optLocked 1 to align the rotor once and wait in state 4 for ext-sat-continue, with the rotor locked, before all repeats at that position without the motion correction (default 0).

#### ext-sat-stop

```clj
(ext-sat-stop)
```

Stops a running measurement and releases the motor.

#### ext-sat-continue

```clj
(ext-sat-continue)
```

Continues a measurement that waits for the rotor to be locked, see optLocked.

#### ext-sat-state

```clj
(ext-sat-state)
```

Returns (state . runs), where runs is the number of runs done so far. The states are:

| State | Meaning |
|---|---|
| 0 | Idle |
| 1 | Starting |
| 2 | Running |
| 3 | Done |
| 4 | Holding the aligned rotor until ext-sat-continue |
| -1 | Stopped |
| -2 | Fault |
| -3 | A run took longer than it may |
| -4 | The firmware has no raw drive of the bridge for packages |
| -5 | The voltage is too low for the resistance at the current, or the align current too low for it |
| -7 | Timed out waiting for the rotor to be locked |
| -8 | A current or the input voltage went out of its limits, or the current limits are too low |
| -9 | The motor was not off and at rest, or did not come to rest after a run |
| -10 | An interrupt of the motor came late |
| -11 | The current did not follow the ramps, or the configuration does not allow the drive |

#### ext-sat-result

```clj
(ext-sat-result angle-index polarity bin)
```

Returns the point of one of 16 bins of the current at one angle, with polarity 0 for positive and 1 for negative current, as the list

```clj
(id iq psi-d psi-q n)
```

Where id and iq are the mean measured currents in A, with the current across the angle that the current controller leaves, and psi-d and psi-q the flux linkages in Wb, in the frame of the rotor and corrected for the motion. psi-d is the change of the d axis flux from the magnet flux. n is the number of runs that measured the bin. Returns nil for bins that no run measured with both rising and falling current.

#### ext-sat-dir

```clj
(ext-sat-dir angle-index)
```

Returns the list

```clj
(angle target peak ramp drift-par drift-perp duty motion swing)
```

Where angle is in degrees from the q axis towards negative id, target the peak current that the angle aims for and peak the one of the last run in A, ramp the time of each ramp in seconds, drift-par and drift-perp the largest flux along and across the current at the end of a run in Wb before the correction, duty the largest voltage over the most that the drive takes, motion the largest turn of the rotor in electrical degrees, from the fitted scale, and swing the largest amplitude in electrical degrees of the swing of the rotor at the end of the alignments, from the voltage across the align current and the configured flux linkage. Values of duty close to 1 mean that the ramps reached the voltage limit.

#### ext-sat-info

```clj
(ext-sat-info)
```

Returns the list

```clj
(dt settle angles k-motion trace-length order repeats-logged locked why why-a why-b why-c)
```

Where dt is the control loop period and settle the time the current is left to settle, both in seconds, angles the number of angles, k-motion the fitted scale of the motion correction, above zero for rotor motion toward the current, trace-length the number of samples of the trace of the first run on the q axis, order the triangle order as for ext-sat-start repeats-logged the number of repeats that ext-sat-rep has, up to 12, locked 1 when the rotor was locked, which leaves k-motion at 0, and why the check that stopped the last run, with the values it saw in why-a, why-b and why-c, see WHY_ in c_libs/motor_detect/raw_drive.h.

#### ext-sat-rep

```clj
(ext-sat-rep repeat)
```

Returns the list

```clj
(position order side psi-d...)
```

Where position is the rotor position of the repeat in electrical degrees, order 1 for the positive triangles first and -1 for the negative ones, side the side the rotor was aligned from, 1 or -1, or 0 when locked, and psi-d for each of the 16 bins the d axis flux on the q axis of the positive polarity less that of the negative one, in Wb with the motion correction, or nan where a polarity has no data. By symmetry it is zero. Returns nil past the repeats that ran.
