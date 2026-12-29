# Sensorless Setup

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
| Saturation Model | about 3 s | The saturation model, uses it for the observer, MTPA and the decoupling, and turns MTPA on when it gains 1 % |
| LC-HFI | about 15 s | The cross response profile, and selects LC-HFI as the sensor mode |

LC-HFI takes longer on a motor with little saliency.

The plot is on the left in landscape and on top in portrait, with a panel beside or below it that scrolls. Stop and the status sit above the plot, and chips above the plot pick the plot. The copy button beside the chips copies the plot as an image, in VESC Tool versions that can put an image on the clipboard and not on Android, where Qt cannot. The panel has Full Setup, the calibrations, and the result of the last one with Apply and Reload.

## Full Setup

Runs every step that a motor needs, and writes the result of each to the motor configuration before the next, as the next one starts from it:

1. **Temperature sensor:** writes the motor temperature sensor type that was picked, see below.
2. **Detection at 20 W:** the motor detection with a power loss that any motor takes, for the heating test.
3. **Heating test:** finds the motor current limit, see below.
4. **Motor detection:** the detection of the setup wizard of VESC Tool, with the power loss of the heating test. It measures the resistance, the inductance and the flux linkage, spinning the motor, and sets the current limits, the current controller gains and the observer gain. It is tried up to 3 times.
5. **Flux Observer**
6. **Saturation Model**
7. **LC-HFI**, when it is picked. It becomes the sensor mode.
8. **Battery:** writes the battery type, the number of cells and the voltage cutoff, see below.

The sheet asks for:

* **Power loss by hand:** leaves out the heating test and the detection before it. The motor types of the setup wizard then set the power loss, which can be changed. The motor current limit is the current at which the resistance of the motor loses this much, within what the controller allows.
* **Battery:** the type, the number of cells and the current limits, see below.
* **Motor temperature sensor:** see below.
* **LC-HFI:** whether to calibrate it and select it.

A calibration that fails is left out, and the motor runs without it: the configuration from the steps before is complete. The setup stops when a detection or the heating test fails, and when a calibration stops for a reason that the next ones would stop for as well: Stop, a motor configuration that does not allow it, no raw drive in the firmware, or a lost connection. The panel lists the steps with what each wrote, or why it failed.

### Heating Test

A power loss that is guessed from the size of the motor is easily wrong. The heating test measures how fast the winding heats instead. The motor should be cold and the rotor free.

1. It turns a current in open loop, one electrical turn in half a second, so that all phases heat evenly.
2. The resistance rises with the temperature of the copper, by 0.39 % per K. The test starts at a quarter of the 20 W and takes four times as much until the resistance rises clearly, for up to 20 s at each current. It stops at a rise of 4 %, which is 10 K, and at 80 % of the current limit of the hardware.
3. The heating goes with the square of the current, so that gives the current that heats the winding by 2.7 K/s. This rate is from a large motor that takes 450 A in practice, where the test measured 0.321 K/s at 155 A.
4. The setup waits until the winding is within about 2 K of where it started, for up to a minute, as the detection takes it as cold.

The limit is at most the one of the hardware, which is known also with firmware that does not limit to it. A motor that is much too large for the controller does not heat clearly, and then it gets the limit of the controller.

It is a limit for bursts: at 2.7 K/s a typical motor goes from 25 to 100 °C in about half a minute, and it takes about 40 % of that current continuously. So the motor needs a temperature limit that follows the winding. The setup says when there is no sensor, or when the sensor stayed behind the winding in the test, and suggests the sensor type Estimate of the firmware.

The resistance includes the bridge, unless the phase filters are enabled, and the bridge does not heat as the winding does. In simulations the limit was 1 to 13 % high on most motors, and 30 % on one where the bridge is more than a third of the resistance.

The ERPM of the open loop and of sensorless operation follow from the flux linkage, as those where the back-EMF is 0.42 and 2.4 V, within 300 to 1400 and 2000 to 4000. That is about what the motor types of the setup wizard have.

### Battery

The sheet starts with the configured number of cells when the input voltage fits it, and else with the guess of the setup wizard. It shows the voltage per cell and which numbers of cells fit. Several can: 48 V is 12 to 16 Li-ion cells, and a bench supply says nothing about the battery. So the setup only runs after the number is confirmed, as a wrong one overdischarges the battery.

The current limits start at the configured ones, and the detection writes them. They can not be set above those of the hardware. Take what the battery and its BMS allow, divided by the number of motor controllers.

The cutoff is the cautious one of the setup wizard: 3.4 to 3.0 V per cell for Li-ion and 2.9 to 2.6 V for LiFePO4. For lead acid it stays as it is. It is written last, so that a bench supply with less voltage than the battery does not limit the current of the other steps. When the setup stops before that, the cutoff has not changed. The sheet warns when the input voltage is already below the configured cutoff.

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

After the Saturation Model a table compares the parameters of the measured saturation model with the configured ones, and gives the largest flux error of each model at the measured points and the MTPA gain.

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

The saturation model is fitted to those points as Standstill Saturation fits it, with its own Lq0 and Ld0, the best fit over all currents. The fit runs a part at a time with a progress bar, and Full Setup waits for it. Fit again runs it again after the flux linkage or the motor inductance changed. The motor inductance stays at that of the motor detection, at zero current, which Kp is tuned for and which the fit keeps Kp below with gain scheduling. Apply leaves the use of the model for Kp as it is.

Apply turns MTPA on when, with the measured model, it gives at least 1 % more torque than the same current on the q axis, up to the measured current. Only negative d current counts, as the rays measure no positive one. Otherwise MTPA stays as it is.

### LC-HFI

1. Scans the rotor with voltage pulses to find the saliency and the magnet pole.
2. Pulls the rotor to known angles with current and scans again.
3. Reverses the q current faster than the rotor can follow, at several currents, and measures how load turns the axis of largest response.
4. Runs the scan that LC-HFI starts with at lower and lower currents, at four of the known angles. Reference Current becomes the smallest one that found the pole every time, with a margin of up to four times. That makes the start as quiet as the motor allows, also with a high motor current limit.

Load Current is the largest current of step 3. It goes with the motor current limit, as the angle has to be right up to there.
