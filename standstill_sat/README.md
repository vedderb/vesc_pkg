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

Flux and Saturation Explained below has the background, and Plots how to read each plot.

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
2. Lock the rotor without turning it. Any turn while locking turns the axes of every run, which mixes ψq into ψd.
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
  * the difference of ψd on the q axis between the polarities in each repeat, with its rotor position in electrical degrees, order and side, in columns by the current of the bins
  * the first run on the q axis sample by sample: the current reference, the measured current along and across it, the flux along it without any correction, the modelled displacement and the q axis flux that the motion correction takes for it

## Flux and Saturation Explained

The plots need four ideas: field, flux, inductance and saturation. If you know them, go on to Plots below.

The examples here and in the plots are of a made-up motor with 5 pole pairs, a flux linkage of 15 mWb and, at zero current, an Lq of about 60 µH and an Ld of about 42 µH. The configuration has 57 µH and 41 µH. It was measured to 300 A with 200 A on the d axis. A real motor gives other numbers, but the same kinds of shapes.

### Magnetic Field

A magnet fills the space around it with a magnetic field, drawn as field lines. They leave the north pole, loop around and enter the south pole. Where they are close together the field is strong.

A current makes a magnetic field too. In a coil the fields of all turns add up, so a coil carrying current behaves like a bar magnet. Reverse the current and the poles swap. A motor is built from these two things: permanent magnets on the rotor and coils on the stator.

![A permanent magnet and a coil carrying current have the same field](img/magnet-and-coil.svg)

### Flux and Flux Linkage

Flux, Φ, is the amount of field that passes through an area. Think of it as the number of field lines through a loop of wire. A coil has many turns, and the flux goes through each of them. Added up over all turns that is the flux linkage ψ, measured in weber (Wb). In a motor it is a few to some tens of mWb. That is what the windings see, so it is what the package plots, and where this page says flux it means flux linkage.

![Flux counts the field lines through one turn, flux linkage through every turn](img/flux-linkage.svg)

### It Takes Voltage to Change the Flux

When the flux linkage of a winding changes, a voltage appears across it. Together with the resistance R the voltage at the winding is

```
v = R * i + dψ/dt
```

Most of what a motor controller does follows from this:

* When the motor spins, the magnets move past the coils. The flux linkage changes, and the motor generates a voltage, the back-EMF.
* To change the current the controller must change the flux, which takes voltage and time.
* Turned around it tells how to measure flux: integrate the voltage that is left after the resistance has taken its share. That is what this package does.

### Iron and Inductance

A coil in air makes little flux. On iron the same coil makes many times more, as iron carries flux hundreds to thousands of times more easily than air. The stator and the rotor guide the flux to where it does its work, across the thin air gap between them.

![The same coil in air and on iron](img/iron-core.svg)

The flux that a coil makes for each amp is its inductance, L = ψ / i. As long as L stays the same, the flux is a straight line against the current. In iron it does not stay the same.

### Saturation

Iron is made of tiny regions, the magnetic domains, each of them a small magnet. Without a field they point every way and cancel out. The field of a current turns them toward it, and every domain that turns adds its own flux.

There is only so much to turn. Once most domains point along the field, each extra amp adds less flux. When all of them do, the iron is saturated, and extra current adds only what it would in air. Electrical steel saturates at about 1.6 to 2 T.

![Flux against current in iron, and its domains at three currents](img/saturation.svg)

On a plot of flux against current, saturation bends the straight line over. It does no damage: the iron recovers as soon as the current falls. But it changes the numbers that the firmware works with: the inductance, the current angle that gives the most torque, the inductance that the sensorless observer needs, and how the current controllers respond.

### Two Kinds of Inductance

Once the curve bends, the inductance can mean two different slopes:

* **Apparent inductance, ψ / i:** the slope of the straight line from zero to the point. It says how much flux there is in total at that current. The torque, MTPA and the observer depend on it.
* **Incremental inductance, dψ / di:** the slope of the curve itself at the point. It says how much the flux changes for a small change of the current. The current controllers and HFI respond to it.

![The two inductances at a point P of the curve, and both against current](img/two-inductances.svg)

On a straight line they are equal. On a bending curve the incremental inductance falls faster and further. In the example at 280 A the apparent inductance has fallen from 60 to 37 µH and the incremental one to 21 µH.

### The d and q Axes

The motors that the firmware runs with field oriented control have a stator of iron with teeth and three phases of winding in the slots between them, and a rotor with permanent magnets. Outrunners have the rotor outside the stator, but work the same.

![Cross section of a motor with 12 slots and 4 magnet poles](img/motor.svg)

A north and a south pole of the rotor make a pole pair. As the rotor turns by one pole pair, everything electrical goes through one full cycle of 360 electrical degrees. All angles in this package are electrical.

Field oriented control looks at the motor from the rotor, with two axes that are fixed to it:

* The **d axis** points along the north pole of the magnets.
* The **q axis** is 90 electrical degrees ahead of it, between the poles.

The three phase currents become two numbers that are constant while the motor runs steadily:

* **iq** makes torque. It pulls on the poles from the side.
* **id** points along the magnets. Negative id works against their flux, which is field weakening, and positive id adds to it.

The flux becomes ψd and ψq in the same way. The package gives the angle of the current from the q axis toward negative id: 0° is pure iq and 90° pure negative id.

![The current and the flux seen from the rotor](img/current-and-flux.svg)

Without saturation the fluxes are simple, with λ the flux of the magnets, which is the flux linkage in the motor configuration:

```
ψd = λ + Ld * id
ψq = Lq * iq
torque = 1.5 * p * (ψd * iq - ψq * id)
```

where p is the number of pole pairs.

The first part of the torque, from λ, is the magnet torque. The rest is the reluctance torque: when Lq is larger than Ld, some negative id adds torque. The current angle that gives the most torque for a given current is MTPA, maximum torque per amp.

With saturation Ld and Lq change with the current, and ψd falls with iq. The package measures the real ψd and ψq instead of assuming them.

### Why Lq and Ld Differ

To flux, a magnet is almost like air. The flux of the d axis has to cross the magnets, so Ld is low. The flux of the q axis passes between them through iron, so Lq is higher. That is so when the magnets are buried in the rotor. When they sit on its surface both axes cross them, and Lq and Ld are about the same.

The same thing decides where the motor saturates. The q axis makes more flux per amp, so it fills the iron first, and Lq usually falls more with current than Ld.

![The flux of both axes in a motor with buried magnets, and the iron that they share](img/flux-paths.svg)

### Cross Saturation

The two fluxes pass through the same teeth and back iron. Where that is close to saturation, the flux of one axis takes room from the other:

* **iq lowers ψd:** the q axis flux leaves less room for the flux of the magnets, so at high torque ψd drops, and the torque per amp with it.
* **id changes Lq:** negative id cancels some of the magnet flux, which frees room, and Lq rises. Positive id adds to it, and Lq falls. On some motors Lq falls with id of either sign.

The two effects are tied together: ψd changes with iq as much as ψq does with id, which follows from the conservation of energy. This is why the plots have several lines and not one.

### The Flux Map

The result of a measurement is the flux map: ψd and ψq at every combination of id and iq that was measured. Each plot draws lines through this map, and the small map in the pictures below shows where they are.

![The current plane with the measured angles and the area that the map covers](img/current-plane.svg)

At standstill the magnets induce no voltage, so their own flux λ never shows up in the measurement. The map only has the change of the flux that the current makes. That is why the d axis plots show ψd - λ, and why this package cannot measure the flux linkage. Where the whole ψd is needed, as for the torque, the package adds the flux linkage of the configuration.

## Plots

The note of each plot is below it. How the plots are computed is under Analysis below.

| Plot | Shows | Matters for |
|---|---|---|
| Flux Q | ψq against iq | observer, torque |
| Flux D | ψd - λ against id | torque per amp, field weakening |
| Inductance | ψ / i against current | observer, MTPA |
| MTPA Angle | the angle of the most torque | MTPA |
| MTPA Error | what the firmware angle loses | MTPA |
| Observer | the inductance that the observer needs | sensorless operation |
| Observer Error | the angle error of the observer | sensorless operation |
| Model | the fitted model against the map | all that uses the model |
| Incremental | dψ / di along the MTPA currents | current controllers, HFI |

### Flux Q

The q axis flux against iq at a few fixed values of id. The points are those measured at id = 0, with both polarities. The solid lines are from the map with id at 25, 50 and 75 % of the largest negative d axis current, and the dotted ones at the same positive id. The dashed line is what the Lq of the configuration predicts, which the firmware assumes without the saturation model.

![The Flux Q plot of the example motor](img/flux-q.svg)

1. **Saturation:** the curve bends away from the dashed line, as each extra amp adds less flux. At 280 A it is 35 % below.
2. **The configured Lq:** near zero current the measured curve should run along the dashed line. If it starts out steeper or flatter, the Lq of the configuration is off. The motor detection measures with short voltage pulses at a higher frequency, where eddy currents in the iron can make it read lower.
3. **Cross saturation:** with negative id the same iq makes more flux, and with positive id less. The spread of the lines is the cross saturation.
4. **Symmetry:** the left half should be the right half turned upside down. If the polarities clearly differ, the rotor turned too much or the measurement is noisy.
5. **Near zero** the slope is Lq at zero current, which Apply writes as the motor inductance and its difference.

> [!TIP]
> Straight and on the dashed line: no saturation in this range, and the configuration fits. Bending over early: the firmware needs the saturation model, or the observer angle and MTPA drift with the load. Lines far apart: Lq depends on id as well.

### Flux D

The change of the d axis flux from the magnet flux against id. The points are those measured on the d axis, with both polarities, and the lines are from the map with iq at 25, 50 and 75 % of the largest current. The dashed line is from the Ld of the configuration.

![The Flux D plot of the example motor](img/flux-d.svg)

1. **Negative id** works against the magnets, which field weakening uses to lower the back-EMF at high speed. With part of the magnet flux cancelled the iron is less loaded, so this side is often straight or even steeper than the dashed line.
2. **Positive id** adds to the flux in iron that the magnets already load, so it saturates sooner and the curve flattens.
3. **Cross saturation:** the lines with iq are below the one without. At id = 0 the gap is how much of the magnet flux is lost under load, here 1.1 mWb at 225 A, or 8 % of the 15 mWb. The torque per amp falls by about as much.
4. **The configured Ld:** near zero current the measured line should run along the dashed one.

That the two sides of the curve differ is normal. When the lines with iq drop far, a torque estimate from the flux linkage alone reads high at high current.

> [!WARNING]
> Too much negative id can demagnetize the magnets for good, more easily when they are hot. The package stays within the D current that you set. Keep that within what the motor is rated for.

### Inductance

The apparent inductances, which is the same map with the flux divided by the current. The Lq lines are ψq / iq at the same values of id as in Flux Q, and the Ld lines (ψd - λ) / id of the points on the d axis. The dashed lines are the configured ones. The lowest 10 % of the current is left out, as dividing a small flux by a small current magnifies the noise.

![The Inductance plot of the example motor](img/inductance.svg)

1. **Lq falls with current:** from 58 µH at 30 A to 38 µH at 270 A. Where the line starts to fall is where the iron starts to saturate.
2. **Negative id raises Lq** and positive id lowers it. At 60 A it is 68 µH with -150 A and 46 µH with +150 A.
3. **Ld at negative id** rises a little, to 48 µH at 190 A, as the current relieves the iron.
4. **Ld at positive id** falls, to 37 µH, as the current adds to the magnet flux.
5. **The configured values:** a measured line that starts on its dashed line and stays flat means that the configuration fits at all currents.

### MTPA Angle

For each current, the angle that gives the most torque on the map, next to the one that the firmware uses.

At a given current the angle decides how it splits into id and iq. At 0° there is all of the magnet torque. Turning toward negative id gives up some of that but adds reluctance torque, when Lq is larger than Ld. Without saturation the best angle grows with the current. With it Lq falls toward Ld, the reluctance torque shrinks and the best angle falls back. Where Lq has saturated below Ld the best angle is negative: a little positive id gives more torque.

![Torque against the current angle at three currents](img/torque-angle.svg)

The top of each curve is flat: within about 4° of the best angle the torque is within 0.3 % of the best. The firmware angle without the saturation model grows with the current and ends further down the slope each time, here 0.04, 2.4 and 9.0 % less torque.

![The MTPA Angle plot of the example motor](img/mtpa-angle.svg)

1. **At low current** the best angle is a few degrees, as a little negative id helps while Lq is above Ld.
2. **At high current** it falls below zero, to -10° at 285 A.
3. **The firmware angle** without the saturation model keeps rising, to 15°, as it uses Lq - Ld at zero current. The note gives what that costs. It is 0 when MTPA is off.
4. **The band** holds the angles that give at least 99.7 % of the most torque. They are all about as good, and a small error of the map moves the best angle by degrees. That is why only bins with at least 3 runs count.
5. **The fitted model** is the angle where the firmware MTPA settles after Apply. Here it loses less than 0.1 %.

Red dots mark currents where the most torque is at the edge of the measured d axis current, so the real maximum may be beyond it. They are left out of the losses.

> [!TIP]
> Firmware line inside the band: MTPA works as configured. Firmware line leaving the band: the firmware gives away torque there. Apply writes the fitted model and sets its MTPA bit, so that the firmware MTPA follows the purple line when it is on. Red dots: measure again with a larger D current, within what the motor is rated for.

The angles depend on the flux linkage of the configuration. The smaller it is, the more the reluctance torque counts and the further the angle moves from zero.

### MTPA Error

What the firmware angle, and that of the fitted model, give away against the best angle of the map, in two ways:

* **Less torque**, solid: at the same current the torque is lower than the most that the map gives.
* **More copper loss**, dashed: the best angle gives the same torque with less current. The copper loss, the heat in the windings, grows with the square of the current.

![Torque against current at the best angle and at the firmware angle](img/torque-current.svg)

![The MTPA Error plot of the example motor](img/mtpa-error.svg)

1. **The torque loss** grows with the current, to 9.0 % at 285 A.
2. **The copper loss for the same torque** grows faster, to 23 %. That is heat that gives no torque. The package takes it from a line fitted to the torque, so it differs a little from the 22 % above.
3. **About twice as much:** at 165 A the firmware angle gives 1.0 % less torque and costs 2.2 % more copper loss.
4. **With the fitted model** both stay within 0.1 %.

> [!TIP]
> A fraction of a percent: the firmware MTPA works well enough as configured. Several percent at the currents that the motor runs at: Apply writes the fitted model, and the purple lines show what is left with it.

### Observer

Along the currents that the firmware MTPA commands, the inductance that the sensorless observer needs, next to the one that the firmware uses.

Without a position sensor the firmware finds the rotor angle with an observer. It integrates v - R * i, which gives the flux of the windings. Part of that is from the current, L * i, and the rest is from the magnets, which point along the d axis. So it takes off L * i, and the angle of what is left is the rotor angle.

That works only with the right L. The angle is right when nothing is left on the q axis, which is when L = ψq / iq, the apparent Lq at the current where the motor runs.

![The flux less L * i with the inductance that is needed and with the one of the firmware](img/observer-vectors.svg)

![The Observer plot of the example motor](img/observer.svg)

1. **The needed inductance falls** as the q axis saturates, from 58 to 39 µH.
2. **The firmware inductance** without the saturation model is between the Ld and Lq of the configuration, by the angle of the current. It stays near 57 µH and is far too large at high current.
3. **The model** follows the needed line. The firmware uses it after Apply.
4. **At low current** the lines should meet. If they do not, the Lq of the configuration is off.

The note gives what that means for the angle: 17.8° off at 285 A without the model, and 0.2° with it.

### Observer Error

The same as an angle: how far the observer is from the d axis of the rotor, along the same currents.

```
error = atan((ψq - L*iq) / (ψd - L*id))
```

Below zero the observer lags behind the rotor, as its L is too large. Above zero it leads, as its L is too small. The controller puts the current where it wants it on the axes that the observer sees, so on the axes of the rotor it is turned by the error.

![The axes of the observer against those of the rotor](img/observer-axes.svg)

A few degrees cost little torque. Tens of degrees cost a lot, and a sensorless motor can lose the rotor under load, stutter or stall.

![The Observer Error plot of the example motor](img/observer-error.svg)

1. **Without the model** the error grows with the current, to -19° at 285 A.
2. **With the model** it stays within 0.2°.
3. **At low current** the error is small, as it is the error of the inductance times iq, against the flux linkage.

Without the model uses Lq and Ld at zero current as this run measured them, which Apply writes, and not those of the configuration now. That way the lines differ only by the model. It is also why the error differs a little from the note of the Observer plot.

> [!TIP]
> A few degrees over the currents that the motor runs at: the observer is fine. Far from zero at high current: Apply writes the model and sets its Observer bit. The purple line far from zero too: the model does not follow the map there, and the Model plot shows where.

The larger the flux linkage of the motor, the smaller the angle for the same error of the inductance.

### Model

The apparent inductances of the map, as in the Inductance plot, next to those of the fitted model, dashed. The fit uses the points with id at or below zero, where the firmware runs, so that is where the lines should lie on each other.

![The Model plot of the example motor](img/model.svg)

1. **At negative id** the model is on the map, except at the lowest currents, where the inductance is noisy.
2. **At positive id** Lq is not a part of the fit. Here it still follows within a few percent.
3. **Ld at positive id** is not a part of the fit either, and is about 1 µH off.

The Result section gives the largest errors of the model. Here they are 0.7 % on ψq and 0.5 % on ψd.

### Incremental

The incremental inductances, the slopes of the flux curves, along the currents that the firmware MTPA commands. The points are from the map and the dashed lines from the fitted model. The flux has two parts, and each can change with two currents:

* **Lqq = dψq / diq:** how much ψq changes for a small change of iq. It sets how fast iq responds to voltage.
* **Ldd = dψd / did:** the same for the d axis.
* **Ldq = dψq / did:** how much ψq changes when id changes, the coupling between the axes from cross saturation. It is also dψd / diq.

![The Incremental plot of the example motor](img/incremental.svg)

1. **Lqq falls much faster than the apparent Lq.** At 285 A it is 23 µH, where the apparent Lq is 39 µH.
2. **Ldd changes little.** Here it rises a bit, as the MTPA currents have negative id, which relieves the d axis.
3. **Lqq falls below Ldd** from about 95 A. To small changes of the current the motor then looks as if its axes had swapped.
4. **Ldq** is small, but not next to the difference between Lqq and Ldd, which HFI relies on.

The dashed lines should follow the points. As slopes they are less accurate than the fluxes, and a few µH apart is normal.

#### The Current Controllers

How far the current moves per volt depends on the incremental inductance: half the inductance, twice the response. Kp is set for one inductance and for a speed of response, the bandwidth. Where the incremental inductance is half of that, the loop is twice as fast as it was tuned for, with less margin against its delays. It overshoots and rings more, and is noisier.

![A step of 100 A with the inductance that the current controller is tuned for, half of it and a third](img/step-response.svg)

This one is tuned for a time constant of 0.2 ms at 25 kHz.

The note gives the bandwidth over the tuned one along the MTPA currents, here 0.89 to 2.16 on q and 0.99 to 1.17 on d, where 1 is as tuned. With the Current Controller Kp bit of the saturation compensation the firmware sets Kp of each axis from the incremental inductance of the model, which keeps it close to 1. The note then says so.

#### HFI

High frequency injection finds the rotor at standstill and low speed. It adds a small, fast voltage and watches the current that follows. The current responds more along the axis with the lower incremental inductance, normally d, so the response is an ellipse with its long axis on d. Ldq tilts the ellipse, and HFI then finds an angle that is off by as much.

![The current response to a small rotating voltage, without and with cross coupling](img/hfi.svg)

Where Lqq comes close to Ldd the ellipse becomes a circle and HFI loses its signal. Where Lqq is below Ldd the long axis is on q instead.

> [!TIP]
> Bandwidth above about 1.5 or below 0.7: the current controllers run far from their tuning at high current, so consider the Current Controller Kp bit or a slower tuning. Lqq close to Ldd: HFI will lose the rotor at that current. Dashed lines far from the points: the model follows the flux but not its slope, which matters for Kp, the decoupling and MTPA.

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

The observer and MTPA only need Lq, the apparent q axis inductance ψq / iq, and ψd. With Lq as its inductance the observer angle is on the rotor d axis, and the flux linkage that it sees is ψd - Lq * id. The torque is 1.5 * pole pairs * iq * (ψd - Lq * id).

```
Lq    = Lq0 * (f + (1 - f) / r)
r     = sqrt(a^2 + 3 * (1 + id / Iqx)^2 * (iq / Iq)^2)
a     = 1 + id / Ix ± (id / Ixx)^2
Ld    = Ld0 / (1 + id / Id ± (id / Idd)^2)
ψq    = Lq * iq
ψd    = λ + Ld * id - ψx
```

* **Lq0 and Ld0:** the inductances of the model at zero current, the best fit over all currents. 0 takes them from the motor inductance and its difference.
* **Floor f:** the part of Lq0 that does not saturate, as the leakage of the slots and the end windings runs mostly in air.
* **Iq:** the saturation of the q axis. At id = 0 the part of Lq above the floor halves at |iq| = Iq, and at high current 1 / Lq of that part grows linearly with |iq|.
* **Iqx:** how id moves the q current where Lq saturates.
* **Ix and Ixx:** the cross saturation, how id changes Lq, linearly and with id^2. The sign of Ixx is that of its term, so Lq can fall with id of either sign.
* **Id and Idd:** the saturation of the d axis around the magnet flux, linearly and with id^2, the sign of Idd as for Ixx.

ψx, the drop of ψd with iq, is minus the change with id of the co-energy of the q axis, Lq0 * (f / 2 + (1 - f) / (r + a)) * iq^2. The flux is then reciprocal, dψd / diq = dψq / did, also in the incremental inductances that the firmware takes from the model.

Each current is 0 when off. The firmware limits a and the denominator of Ld to 0.3, and the fit keeps them above 0.35 out to 1.5 times the measured current. Each control cycle the model takes a square root and a division.

### MTPA in the Firmware

MTPA needs no table. The maximum torque along the current circle is where

```
(Lq - Ldd) * iq^2 + (Ld - Lqq) * id^2 + 2 * Ldq * id * iq + (λ - ψx) * id = 0
```

with the apparent inductances Lq and Ld, the incremental ones Ldd, Lqq and Ldq, and the drop ψx of ψd with iq. Without saturation that is the usual MTPA formula. The firmware solves it for id at the total current i every control cycle, with iq^2 = i^2 - id^2:

```
id      = -2 * a * i^2 / (λ' + sqrt(λ'^2 + 4 * a * (a + b) * i^2))
a       = Lq - Ldd
b       = Lqq - Ld
λ'      = λ - ψx + 2 * Ldq * iq
```

from the model at the measured id and iq and the configured flux linkage. Through the measured currents that settles on the maximum torque of the model within a few cycles.

* It limits id to 0.9 of the current, 64°, as beyond the measured currents the model can ask for nearly all of the current on the d axis.
* Lq - Ld of the model alone would not do, as the incremental inductances fall faster with saturation than the apparent ones. On a motor that saturates strongly that lost 3.6 % of the torque.
* With the model MTPA also runs when Lq and Ld are equal at zero current. When Lq has saturated below Ld it gives positive id, which is then correct.

The package shows the angle where it settles, and the torque that it loses on the map.

### Result Text

The Result section gives:

* The ramp time and how far the rotor turned and swung, in electrical degrees, with a warning when the turn or the voltage limit makes the map less accurate.
* The largest errors of the model, of the largest flux change, at the points that it is fitted to: those with id <= 0, the side that the firmware runs on, in bins with all runs.

What else follows from the fit is in the plots and the table: MTPA Error has the torque that the firmware MTPA loses with the model, Observer Error the angle error of the observer with it, and Incremental its incremental inductances.

## How It Works

### Measurement

Each run is at one angle and one rotor position:

1. Current aligns the rotor and holds it for 1 s.
2. The current is held at zero for 30 control cycles, so that what the align current left decays.
3. Four triangles of current at the angle, with 8 control cycles at zero before and after them.
4. The package waits up to 0.75 s for the rotor to come to rest.

#### Alignment

Current at a fixed angle turns the d axis of the rotor there and holds it. It is ramped down only right before the triangles, so that cogging has no time to turn the rotor away.

![Aligning the rotor, and the current triangles that follow](img/align.svg)

The rotor follows the current like a mass on a spring with hardly any damping, as the current controller cancels the voltage that its motion induces. So the current and its angle start and stop smoothly, as a step would set the rotor swinging. Whatever swing is left turns the axes of the run by its angle, which mixes ψq into ψd. It is measured over the last 0.3 s of each hold, from the voltage across the current.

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

![One run on the q axis with ramps of 1 ms, and its flux against the current](img/triangles.svg)

The voltage is high while the iron is not saturated and falls near the peaks, where the same change of current needs less change of flux. Its integral less R * i is the flux, which gives the same curve for both polarities.

The positive triangles measure the quadrant of negative id and positive iq, and the negative ones the quadrant of positive id and negative iq, which mirrors to positive iq. That covers the half plane of positive iq, which by symmetry is the whole map.

#### Current Controller

The package drives the bridge itself through the raw drive of the firmware, with its own current controller. Every control cycle it sets the voltage that moves the current to the next step of the ramp. The inductance for that is the configured one, scaled by the one that the ramp measures, as it falls with saturation. It also takes out half of what the current is off. So the current reaches the peak in every run, where the current controller of the firmware lagged the ramp by its time constant.

As the package drives the bridge itself, the sensor mode, HFI and the direction inversion of the configuration do not matter, and the configuration is left as it is.

#### Flux From the Voltage

The flux linkage is the integral of v - R * i along the current and across it, every control cycle, with the voltage that the raw drive applied. That gives the flux against the current along the whole ramp, without differentiating.

* The flux across the current is the cross saturation, such as the drop of ψd with iq.
* The flux over the current is the apparent inductance, which the MTPA equations and the observer use.

#### Dead Time

The dead time of the bridge takes a voltage with the sign of each phase current. The current controller adds it, and the integral takes it out again, from the configured dead time at the measured current. Its sign turns over one step of the ramps, as the ripple turns the current near zero. At the reference instead, which the current lags or leads, its error turned sign where the triangles meet at zero and left an offset in ψd. What the dead time differs from the configured one by is odd in the current and cancels between the triangles.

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

When the rotor turns, the magnet flux adds λ * sin(angle) to the q axis flux and λ * (cos(angle) - 1) to the d axis flux. The rotor turns furthest during the middle two triangles, so the polarities differ.

The library integrates the torque twice, from the measured current and flux. That gives the shape of the turn but not its scale, as the inertia is not known. On the q axis the true flux is odd in the current, so the scale is fitted to what the polarities differ by there, over the bins of each run, as the motion turns around with the order of the triangles. The correction is then applied to all angles.

#### Resistance Measurement

Measure resistance uses the measurement of the motor detection, the voltage at a DC current, at two currents: the larger of the align current and half of the current, within the motor current limit, and half of that. The slope between them is the resistance. The dead time adds a voltage that does not grow with the current, which the voltage over the current at one current, as the detection measures it, includes. When the measurement fails, by a fault or as the voltage does not grow with the current, nothing is run.

### Analysis

#### Map

Between the angles the map is interpolated along the measured rays, linearly in the current and with a cubic spline across the angle. It only reaches the currents that each angle measured.

#### MTPA Angle

The torque is 1.5 * pole pairs * (ψd * iq - ψq * id), with ψd from the configured flux linkage plus the measured change. The search reaches positive id too, where a saturated Lq has fallen below Ld.

* The maximum is flat at high current, so the curve and the losses use only bins with at least 3 runs. A single noisy bin at the top of the map moved it by 15° on one motor.
* Where the band within 0.3 % of the best torque is wide, a small flux error in one bin moves the best angle by degrees.
* Angles at the edge of the measured range are left out of the losses.

#### MTPA Error

The copper loss for the same torque follows from the current where the best angle gives that torque, as the copper loss grows with the square of the current. That current is from the slope of the best torque with the current, from a cubic through zero fitted to it, as from one current to the next it follows the noise of the bins. Near the maximum a small torque loss costs about twice as much in copper loss. Only the currents where the maximum is within the map count, with the bins with at least 3 runs.

#### Observer

The inductance that the firmware observer uses is the q axis inductance of the saturation model when it is configured, and otherwise the one between Ld and Lq with the angle of the current. Observer Error takes that one from the Lq0 and Ld0 that Apply writes. The flux linkage is the configured one.

#### Incremental Inductances

* Lqq = dψq / diq and Ldd = dψd / did set the response of the current on each axis.
* Ldq = dψq / did, from cross saturation, couples the axes and turns the axis that HFI finds away from the d axis.

With saturation they fall faster than the apparent ones. The map values are central differences over about one bin. Kp is tuned for the motor inductance, so the bandwidth of an axis is that inductance over the incremental one of the axis. With the Current Controller Kp bit of the saturation compensation it is the inductance that the firmware sets Kp for over it.

#### Inductances at Zero Current

Each is the slope at zero of a cubic through zero, fitted to the flux on its axis for both polarities up to 30 % of the largest current. The even term takes up the asymmetry of the d axis, where positive id saturates the iron that the magnets already load. In the simulation that was within 0.5 % of the true value with the exact resistance.

#### Model Fit

The fit is least squares of ψd and ψq at the points with id <= 0 by Levenberg-Marquardt, from three starts. It runs a part at a time, so the UI stays responsive. The flux linkage only scales it, and the configured inductances count only when those at zero current were not measured, so it does not run again when the configuration changes. Bins that not every run of their angle and polarity filled are left out. A run fills a bin when both of its triangles of that polarity cross it, rising and falling. The flux differs between the runs, with the position and the motion of the rotor, so their average jumps, and the false slope there held the d axis inductance of the whole model at down to 40 % of the measured one on one motor.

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
(ext-sat-start current current-d
    optAngles optRampMs optAlignCurrent
    optRepeats optDeadTimeUs optRes
    optOrder optLocked)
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

## Glossary

| Word | Meaning |
|---|---|
| Apparent inductance | Flux over current, ψ / i: the slope from zero to a point of the flux curve. |
| Bandwidth | How fast a current controller follows a change of the current it is asked for. |
| Bin | One of the 16 ranges of current, for each polarity, that the samples of a run are averaged in. |
| Copper loss | The heat in the windings. It grows with the square of the current. |
| Cross saturation | The current of one axis changing the flux of the other, as both share the same iron. |
| d axis, q axis | Axes fixed to the rotor: d along the north pole of the magnets, q 90 electrical degrees ahead. |
| Electrical degrees | Angles of one pole pair, 360 for each pole pair of the rotor. |
| Flux linkage | ψ, the flux summed over all turns of a winding, in Wb. In the motor configuration it is λ, that of the magnets alone. |
| HFI | High frequency injection: the rotor position at low speed from the response to a small, fast voltage. |
| Incremental inductance | dψ / di: how much the flux changes for a small change of the current. Lqq, Ldd and Ldq. |
| MTPA | Maximum torque per amp: the current angle that gives the most torque for a given current. |
| Observer | The estimate of the rotor angle from voltage and current, without a sensor. |
| Ray | One measured angle of current, from zero outward in the current plane. |
| Reluctance torque | The torque from Lq and Ld being different. |
| Saturation | Iron running out of domains to turn, so that each extra amp adds less flux. |
