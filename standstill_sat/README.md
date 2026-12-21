# Standstill Saturation

Measures the flux linkage map of the motor at standstill, the d and q axis flux at any combination of id and iq up to the full motor current, with saturation and cross saturation. From the map it shows how the motor saturates, where its maximum torque per amp (MTPA) angle is, and how far the inductance that the firmware observer uses is from the one that puts the observer angle on the rotor. It needs firmware with the raw drive of the bridge for packages.

The motor does not have to spin and needs no load motor, dyno or torque sensor. It must be free to turn a little, as the rotor is aligned with current before each run. The torque turns the rotor during each run, which is measured and corrected for, see below. With Locked Rotor it is aligned once and then locked instead.

* **Alignment:** current at a fixed angle turns the d axis of the rotor there and holds it for 1 s. The current is ramped down only right before the triangles, so that cogging has no time to turn the rotor away. The rotor follows the current like a mass on a spring with hardly any damping, as the current controller cancels the voltage that its motion induces, so the current and its angle start and stop smoothly: a step sets the rotor swinging. Whatever swing is left turns the axes of the run by its angle, which mixes psi_q into psi_d, so it is measured over the last 0.3 s of each hold from the voltage across the current.
* **Rotor positions:** each repeat aligns at another angle, which averages the slotting, cogging and differences between the phases. They make the map depend on the position of the rotor, most of all as its 1st, 2nd, 6th and 12th harmonic. Positions evenly over a turn cancel all four, except with 1, 2, 3, 4, 6 or 12 repeats, which divide 6 or 12. With those the positions are chosen for the 6th and 12th harmonic first: 12 repeats cancel all four, 4 and 6 all but under a tenth of the 1st, 3 the 6th and 12th with about a quarter of the 1st and 2nd left, and 2 leave half of the 6th and 12th. 5 repeats and 7 or more cancel all four.
* **Friction:** friction holds the rotor behind the current by an angle that is the same each time the rotor comes from the same side. So the current comes to each angle turning the last 30 degrees toward one side, and the repeats alternate the side. The lag then cancels with an even number of repeats, and is one part in the number of repeats of what it is in each run with an odd number. Each run at an angle aligns again from the same side, which turns the rotor back and forth by 30 degrees.
* **Current triangles:** the current controller ramps the current at a fixed angle in four triangles: positive, negative, negative and positive, or negative, positive, positive and negative, see Triangle Order. Each ramp from zero to the peak is as short as the voltage allows at the configured inductance, and at least the set ramp time and 8 control cycles. The integral of the current and its first moment are zero, so the torque leaves the rotor near where it started. The package drives the bridge itself through the raw drive of the firmware, with its own current controller: every control cycle it sets the voltage that moves the current to the next step of the ramp, with the inductance scaled by the one the ramp measures, as it falls with saturation, and takes out half of what the current is off. So the current reaches the peak in every run, where with the current controller of the firmware it lagged the ramp by its time constant.
* **Bins:** each sample goes into one of 16 bins of the current, by polarity and by rising or falling current. A fast ramp steps over bins in one control cycle, so those bins get the sample interpolated to their middle current between the two samples instead. That lies on the straight line between them, below a flux that bends with saturation: in a simulation with the model of a motor that saturated above 250 A and steps of 21 A, by up to 0.25 % in those bins. Without it they had fewer runs, and on that motor the inductance at zero current came out 20 % high from them. A bin within half a step of the peak is left out, as the current crosses it only where it turns, in some lobes and not in others: in the simulation its flux was off by up to two thirds.
* **Angles:** the runs are at angles evenly from the q axis to the negative d axis. The positive triangles measure the quadrant of negative id and positive iq, and the negative ones the quadrant of positive id and negative iq, which mirrors to positive iq. That covers the half plane of positive iq, which by symmetry is the whole map.
* **Flux from the voltage:** the flux linkage is the integral of v - R * i along the current and across it, every control cycle, with the voltage that the raw drive applied. The dead time of the bridge takes a voltage with the sign of each phase current, which the current controller adds and the integral takes out again, from the dead time of the configuration at the measured current. Its sign turns over one step of the ramps, as the ripple turns the current near zero. At the reference instead, which the current lags or leads, its error turned sign where the triangles meet at zero and left an offset in psi_d. What the dead time differs from the configured one by is odd in the current and cancels between the triangles, see below. The integral gives the flux against the current along the whole ramp without differentiating. The flux across the current is the cross saturation, such as the drop of the d axis flux with iq. The flux over the current is the apparent inductance, which is what the MTPA equations and the observer use.
* **Error cancellation:** the flux is corrected by a line from zero at the start to the value at the end, where the current is back at zero, which removes constant offsets. The errors that are odd in the current, from the resistance and the dead time, cancel between the two triangles of each polarity. A timing error between the voltage and the current shifts rising and falling current in opposite directions, so the result is their mean.
* **Cross current:** the current controller does not keep the current exactly at the angle. During the ramps the current across it reached about 10 % of the current, in opposite directions on rising and falling current, which leaves several A in the mean. That current is real and moves the flux like any other, so each point has the measured current vector. The map moves the flux of each point back to the angle of its ray, along the slope of the flux between the neighbouring angles at the same current. In the fit the points of the q axis count as id <= 0 also where the cross current puts them at a little positive id.
* **Motion correction:** when the rotor turns, the magnet flux adds psi_m * sin(angle) to the q axis flux and psi_m * (cos(angle) - 1) to the d axis flux. The rotor turns furthest during the middle two triangles, so the polarities differ. The library integrates the torque twice, from the measured current and flux, which gives the shape of the turn but not its scale, as the inertia is not known. On the q axis the true flux is odd in the current, so the scale is fitted to what the polarities differ by there, over the bins of each run as the motion turns around with the order of the triangles, and the correction applied to all angles.

The angle is from the q axis towards negative id, so 0 is pure q axis current.

## Usage

Set the current to the highest current the motor will run at, and the d current to the negative d axis current that MTPA or field weakening needs at that current, which is about 0.5 to 0.7 of it. Each run stays within both, and within 85 % of the motor current limits, as the current runs ahead of the ramps where the iron saturates. Negative d axis current works against the magnets, so stay within what the motor is rated for. With a d current of 0 only the q axis is measured, and the motion correction then has only the q axis too.

Keep the ramps short. The rotor turns by an angle that grows with the square of the ramp time and falls with the inertia. The UI shows how far, from the fitted scale. In a simulation of the measurement the error after the correction was about 1 % at 6 degrees electrical, 4 % at 20 degrees and 10 % at 30 degrees, and a light rotor at high current can turn too far for any correction. Shorter ramps or less current help, as does a braked or loaded rotor. With a Ramp of 0, the default, they are as short as the voltage allows.

The package drives the bridge itself, so the sensor mode, HFI and the direction inversion of the configuration do not matter, and the configuration is left as it is. The motor must be off and at rest when it starts, and the other motor of a dual controller off as well.

Before the triangles the current is held at zero for 30 control cycles, so that what the align current left decays, and 8 more before and after them. After each run the package waits up to 0.75 s for the rotor to come to rest.

With Measure Resistance on, the resistance is measured first and used in the integral in place of the one in the configuration. The flux is the integral of v - R * i, so the error of R adds to it, most of all at low current: in the simulation a resistance 10 % off moved the inductance at zero current by 6 to 10 %, and 2 % off by 1 to 2 %. The measurement is the one of the motor detection, the voltage at a DC current, at two currents: the larger of the align current and half of the current, within the motor current limit, and half of that. The slope between them is the resistance. The dead time adds a voltage that does not grow with the current, which the voltage over the current at one current, as the detection measures it, includes. When the measurement fails, by a fault or as the voltage does not grow with the current, nothing is run.

Triangle Order sets the triangles positive first, negative first, or alternating between the two with each repeat, which is the default. On the q axis both polarities should give the same d axis flux. On a motor whose rotor turned 18 to 33 degrees electrical during the runs they differed by up to 2.4 mWb, and the difference turned around with the order: the polarity in the middle of the run had the higher d axis flux, as the motion correction is only approximate at that much motion. That set the MTPA angle of the map, which was 1 degree with the positive triangles first and 15 degrees with the negative ones first at 440 A, and 14 degrees from the mean of both. Alternating changes the order together with the side the rotor is aligned from, so that an even number of repeats cancels both the friction and the errors that follow the order. With an odd number one part in their number is left. A braked rotor avoids the motion. The CSV has the polarity difference of the q axis in each repeat, to see whether it follows the order, the side or the rotor position. With a fixed order the side still alternates.

Locked Rotor aligns the rotor once at the first position while it is still free, and then holds it there with the align current for up to 60 seconds, while it is locked. Start becomes Continue, which runs every repeat at that position, as the alignments before the runs cannot turn a locked rotor, and every run takes the d axis to be where the first alignment left it. They still hold the align current before each run, at that position and without the approach from a side, as there is no friction to cancel. The rotor does not turn during the runs, so there is no motion correction and the ramps can be longer, which fills the bins and stays off the voltage limit. The repeats then average only the noise and not the rotor position, so whatever error that position has stays in the map. Lock the rotor without turning it, as the angle it turns by while being locked turns the axes of every run, which mixes psi_q into psi_d. The swing at the end of each alignment then shows how firmly it is locked.

## UI

* **Start:** aligns the rotor and runs the triangles at each angle, repeated and averaged. With Locked Rotor it becomes Continue once the rotor is aligned, to press when it is locked.
* **Apply:** writes the measured motor configuration parameters and the saturation model, see below, to the motor configuration and the controller, after a dialog that lists them with the values now.
* **Reload:** reads the motor configuration from the controller again, and with it updates the table, the fit and the plots, as when VESC Tool reads it.
* **Copy CSV:** copies all points, also without the motion correction as raw_psi_d and raw_psi_q, the information of each angle, k_motion, the fitted scale of the motion correction, which rotor motion toward the current makes positive, the triangle order, whether the rotor was locked, the motor configuration parameters, the fitted model, the fit with a floor of Lq when the firmware does not have it, the map on a grid, the difference of psi_d on the q axis between the polarities in each repeat, with its rotor position in electrical degrees, order and side, in columns by the current of the bins, and the first run on the q axis sample by sample, with the current reference, the measured current along and across it, the flux along it without any correction, the modelled displacement and the q axis flux that the motion correction takes for it, to the clipboard.

The plots, which fill the rest of the window or most of it and can be scrolled to. Drag the grip below a plot to resize it, and double-click it to fit the plot to the window again:

* **Flux Q:** the q axis flux against iq at a few levels of negative id, and dotted at the same levels of positive id, as Lq can fall with id of either sign, next to the line from Lq in the configuration. The measured points at id = 0 show both polarities. Saturation shows as the distance from the dashed line, cross saturation as the distance between the lines.
* **Flux D:** the change of the d axis flux from the magnet flux against id at a few levels of iq, next to the line from Ld in the configuration.
* **Inductance:** the apparent q axis inductance, psi_q / iq, against iq at the levels of id, and the apparent d axis inductance on the d axis for both polarities, next to Lq and Ld in the configuration.
* **MTPA Angle:** the angle of the highest torque at each current from the map, next to the firmware MTPA, which follows the saturation model when it is configured. The torque is 1.5 * pole pairs * (psi_d * iq - psi_q * id) with psi_d from the flux linkage in the configuration plus the measured change. The search reaches positive id too, where a saturated Lq has fallen below Ld. Angles at the edge of the measured range are marked, as the maximum may be beyond it, and are left out of the torque losses. The maximum is flat at high current, so that the curve and the losses use only bins with at least 3 runs: a single noisy bin at the top of the map moved it by 15 degrees on one motor. The shaded band holds the angles within 0.3 % of the best torque: where it is wide, a small flux error in one bin moves the best angle by degrees, and any angle in it is about as good. The note gives the largest loss of the firmware angle over the currents.
* **MTPA Error:** what the firmware MTPA angle and, after a fit, the angle of the firmware with the fitted model lose against the best angle of the map: the torque at the same current, solid, and the copper loss for the same torque, dashed. That copper loss follows from the current where the best angle gives the same torque, as the copper loss grows with the square of the current. That current is from the slope of the best torque with the current, from a cubic through zero fitted to it, as from one current to the next it follows the noise of the bins of the map. Near the maximum a small torque loss costs about twice as much in copper loss. Only the currents where the maximum is within the map, and the bins with at least 3 runs.
* **Observer:** along the currents that the firmware MTPA commands, the inductance that puts the observer angle on the rotor d axis, psi_q / iq, next to the one the firmware observer uses from the configuration, the q axis inductance of the saturation model when it is configured, or else the one between Ld and Lq with the angle of the current, and the one of the fitted model. The note gives the largest angle error of the firmware observer and of the model that follow from the map.
* **Observer Error:** along the same currents, the angle of the observer from the rotor d axis that follows from the map, without the saturation model, with the inductance between Ld and Lq with the angle of the current from Lq0 and Ld0 that apply writes, and with the fitted model. The flux linkage is the one in the configuration.
* **Model:** the apparent inductances of the map next to those of the fitted model, dashed, see below. The MTPA Angle plot also shows the angle that the firmware MTPA formula settles at with the model.
* **Incremental:** along the currents that the firmware MTPA commands, the incremental inductances of the map, the change of the flux with the current, next to those of the fitted model, dashed. The current controllers and HFI see these, and with saturation they fall faster than the apparent ones. Lqq = d psi_q / d iq and Ldd = d psi_d / d id set the response of the current on each axis, and Ldq = d psi_q / d id, from cross saturation, couples the axes and turns the axis that HFI finds away from the d axis. The map values are central differences over about one bin of the measurement. The note gives the bandwidth of the current controllers on the map over the one they are tuned for, with the configuration as it is: Kp is tuned for the motor inductance, and the bandwidth of an axis is that inductance over the incremental one of the axis, or with the Current Controller Kp bit of the saturation compensation the inductance that the firmware sets Kp for over it. 1 is the tuned bandwidth.

Between the angles the map is interpolated along the measured rays, linearly in the current and with a cubic spline across the angle. It only reaches the currents that each angle measured.

## Motor Configuration

After a run a table shows the parameters of the motor configuration, measured, next to the configured ones:

* **Motor Resistance:** the slope of the voltage between the two currents, when Measure Resistance is on. The note gives the voltage over the current at the larger one, as the detection would measure it, and the voltage from the dead time that makes the difference.
* **Motor Inductance and Inductance Difference:** (Ld + Lq) / 2 and Lq - Ld at zero current, as in the configuration. Each is the slope at zero of a cubic through zero, fitted to the flux on its axis for both polarities up to 30 % of the largest current. The even term takes up the asymmetry of the d axis, where positive id saturates the iron that the magnets already load. In the simulation that was within 0.5 % of the true value with the exact resistance. The motor detection measures the inductance with short voltage pulses, at a higher frequency, where eddy currents in the iron can make it lower than here.
* **Current KP and KI:** L / tau and R / tau, as the detection sets them, with the time constant tau that the current controller has now, the configured L over Kp.
* **Flux Linkage and Observer Gain:** not measured. At standstill the magnets induce no voltage, so the map only has the change of the flux with the current. The observer gain follows from the flux linkage.
* **Saturation currents:** those of the fitted model below, as Apply writes them, where off is 0. The floor of Lq only shows when the firmware has it.

Apply writes the measured ones of these, and only those: the resistance only when it was measured, and the inductances and Kp only when both axes were. Kp and Ki keep the time constant of the current controller. With firmware 8.00 or later it also writes the saturation model below: the three saturation currents and the knee current, the floor of Lq when the firmware has it, Id and Ix only when the d axis was measured, and the Observer, MTPA and Decoupling bits of the saturation compensation. The Current Controller Kp bit, the flux linkage, the MTPA mode and the other parameters stay as they are. When the rotor turned more than 30 degrees electrical it writes only the resistance and Ki, as the motion correction is then too far off for the q axis and can even put Lq below Ld.

The pole pairs need rotation too. The fitted model below has its own Lq0 and Ld0, the best fit over all currents, which can differ from the values at zero current.

## Model

A model of the map with four saturation currents and a knee current, the saturation model of the motor configuration from firmware 8.00. The bits of the saturation compensation select what uses it: the observer, MTPA, the cross terms of the current controller decoupling, and Kp of the current controllers. Both need only Lq, the apparent q axis inductance psi_q / iq, and psi_d: with Lq as the inductance the observer angle is on the rotor d axis and its flux linkage is psi_d - Lq * id, and the torque is 1.5 * pole pairs * iq * (psi_d - Lq * id). The model is

```
Lq    = Lq0 / (1 + (sqrt(iq^2 + Ik^2) - Ik) / Iq + id / Ix + (id / Ixx)^2)
Ld    = Ld0 / (1 + id / Id)
psi_q = Lq * iq
psi_d = psi_m + Ld * id - psi_q * (psi_q + Lq0 * iq) * (1 / Ix + 2 * id / Ixx^2) / (4 * Lq0)
```

* **Iq:** the saturation of the q axis. Without the knee Lq halves at |iq| = Iq.
* **Ik:** the knee of the q axis. Below it Lq stays nearly flat, and above it 1 / Lq grows about linearly with |iq|. Many motors follow that better than saturation from zero current: on test maps of several shapes it brought the error of the incremental q axis inductance from 30-50 % down to 2-8 %, and halved the observer error or better, except on a very sharp knee, which it follows only partly. 0 is no knee. It stays below Iq, as otherwise d psi_q / d iq becomes negative at high current.
* **Id:** the saturation of the d axis around the magnet flux. Positive id saturates and negative id relieves it.
* **Ix:** the cross saturation. Negative id raises Lq, and as the flux is reciprocal, d psi_d / d iq = d psi_q / d id, the same parameter sets the drop of psi_d with iq. The exact integral of that has a log; the last term is within 4 % of it until Lq has halved.
* **Ixx:** the cross saturation with id of either sign: Lq halves at |id| = Ixx. On motors where both negative and positive id saturate the iron of the q axis, Lq falls with id on both sides, which Ix alone cannot follow. By reciprocity it makes Ld fall with iq. On the two motors it was tried on it halved the largest error of psi_d. The configuration holds it only with Lq falling, so a fit where Lq would rise with id^2 leaves it off.

Lq0 and Ld0 are the inductances at zero current, which the firmware takes from the motor inductance and its difference. Each current is 0 when off, and the configuration holds up to 3000 A, above which the term is off. The denominators are limited to 0.5, as beyond the measured currents they can reach zero. In the firmware the model takes one division for each control cycle, and with the knee a square root, and Ixx adds five multiplications.

With the model the firmware observer uses Lq at the measured currents as its inductance, which puts its angle on the rotor d axis, and the flux linkage that it sees then, psi_d - Lq * id.

MTPA needs no table. The maximum torque along the current circle is where (Lq - Ldd) * iq^2 + (Ld - Lqq) * id^2 + 2 * Ldq * id * iq + (lambda - psi_x) * id = 0, with the apparent inductances Lq and Ld, the incremental ones Ldd, Lqq and Ldq, and the drop psi_x of psi_d with iq. Without saturation that is the usual MTPA formula. The firmware solves it for id at the total current i every control cycle, with iq^2 = i^2 - id^2, as id = -2 * a * i^2 / (lambda' + sqrt(lambda'^2 + 4 * a * (a + b) * i^2)) with a = Lq - Ldd, b = Lqq - Ld and lambda' = lambda - psi_x + 2 * Ldq * iq, from the model at the measured id and iq and the configured flux linkage. Through the measured currents that settles on the maximum torque of the model within a few cycles. It limits id to 0.9 of the current, 64 degrees, as beyond the measured currents the model can ask for nearly all of the current on the d axis. Lq - Ld of the model alone would not do, as the incremental inductances fall faster with saturation than the apparent ones: on a motor that saturates strongly that lost 3.6 % of the torque. With the model MTPA also runs when Lq and Ld are equal at zero current. When Lq has saturated below Ld it gives positive id, which is then correct. The package shows the angle where it settles, and the torque it loses on the map.

The fit is by least squares. Lq0 and Ld0 are held at those that the firmware will use: the ones at zero current from the motor configuration table, which apply writes, or the configured ones when they were not measured. Then for a given knee current Lq0 / Lq - 1 is linear in 1 / Iq, 1 / Ix and 1 / Ixx^2, and with the cross terms Ld0 / Ld - 1 in 1 / Id. As the cross terms also set the drop of psi_d with iq, they are fitted to that at id <= 0 as well, which needs Ld, so the fit runs twice, the second time with Id from the first. Fitted to psi_q alone they were far from psi_d on a motor where the change of psi_q with id is small. A firmware without Ixx gets a fit without it. Id is fitted to negative id only, where MTPA, field weakening and the observer run, and is positive or off. A motor where only positive id saturates then gets it off, as one Id term cannot follow both sides and a fit over both was wrong on the side that matters. The knee current is searched for, up to 1.5 times the largest current, with that fit for each. Weights turn the residuals into residuals of the flux, and the lowest currents are left out. With noise on the map the knee current and Iq trade against each other, so the knee current can vary between runs while the curve of Lq stays close. A firmware with the saturation model but without the knee current gets a fit without it. Ix is also fitted to the drop of psi_d alone, with Ixx of the fit, and the two values should agree; when they differ a lot the model or the measurement does not hold.

The summary under the status gives the largest errors of the model at the measured points with id <= 0, the side that the firmware runs on and that Id is fitted to, Ix from psi_d alone, and what matters for the firmware: how much torque the firmware MTPA with the model loses on the map, and the observer angle error with the inductance of the model along that MTPA path. It also gives how close the incremental inductances of the model are to those of the map along that path, and the bandwidth of the current controllers on the map with Kp of each axis from the incremental inductances of the model, next to that with the same Kp for both axes. That is the Current Controller Kp bit of the saturation compensation, which apply does not change.

The incremental inductances are derivatives of the fit, so they are less accurate than the fluxes. On a test map where Lq stays flat until a knee, the model's Lqq was up to 14 % from the map, at the highest current, while the flux was within 4 %. Gain scheduling then kept the bandwidth within 0.96-1.14 times the tuned one, against 0.8-2.5 times without it. Without the knee current the model's Lqq was up to 42 % from the map there.

### Floor of Lq

A prototype of a floor that Lq falls towards instead of zero: a part of Lq0, Ll = floor * Lq0, that does not saturate, as the leakage of the slots and the end windings runs mostly in air. Only the rest, the iron part, saturates as above and changes with id:

```
Ll    = floor * Lq0
Lq    = Ll + (Lq0 - Ll) / (1 + (sqrt(iq^2 + Ik^2) - Ik) / Iq + id / Ix + (id / Ixx)^2)
psi_f = psi_q - Ll * iq
psi_d = psi_m + Ld * id - psi_f * (psi_f + (Lq0 - Ll) * iq) * (1 / Ix + 2 * id / Ixx^2) / (4 * (Lq0 - Ll))
```

A floor of 0 is the model above. With a floor the knee current can reach Iq, where the iron flux levels off to a constant, as in iron that saturates through. Without the floor the incremental Lq of the model falls towards zero above the measured currents.

The firmware does not have the floor yet. The package looks for it as foc_sat_lq_floor, a part of Lq0 shown in %. When the firmware has it, the fit includes it and Apply writes it. Otherwise the fit for Apply stays the one without it, and the summary adds what the fit with the floor would give against it, with its parameters in the CSV as floor_fit_*.

The fit searches the floor in steps of 5 % and then 1 %, below the lowest Lq of the points, and keeps it when it is at least 5 % and lowers the flux residuals by at least 10 %. A floor fits any map a little better, taking up some of the noise, of the error of Lq0, or of a shape that differs from the model, so smaller gains are not kept. That takes the fit on a desktop from about 30 to about 140 ms.

On test maps with a 40 % floor and the iron part with the shape of the saturated flux observer of [bldc PR 1033](https://github.com/vedderb/bldc/pull/1033), the fit found a floor of 22-32 %. Where the map reached Lq = 0.55 Lq0, the observer angle error fell from 0.6-0.9° to 0.2-0.3° and the error of the incremental Lq against the true one from 34 % to 10 %, and at 1.5 times the largest measured current it was 15-17 % low instead of 56 %. Where the map reached only Lq = 0.67 Lq0, it found the floor with 0.3 % noise on the map but not with 1 %. A floor under iron that saturates with a sharper knee, or as tanh, was found too low or not at all, as the knee of the model cannot follow those, and so was a floor that changes with id as much as the iron does. On test maps without a floor it kept none.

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
