# Wheel-E

Wheel-E is a VESC package for electric mini-bikes with a wheelie mode similar to the Antic and WFB. The package is a fork of [Refloat](https://github.com/lukash/refloat) used in self-balancing skateboards.

**Use at your own risk!** Electric vehicles are dangerous. The authors are not liable for damage or harm caused by software errors. Not endorsed by the VESC project.

## 1. What you need

* A VESC with IMU and ADC inputs
* A motor with hall sensors
* An analog throttle (connected to **ADC1**)
* An analog or digital brake lever (connected to **ADC2**)
* Optional: a **wheelie button** between **TX** and **GND**
* Optional: a **cruise button** between **RX** and **GND**

## 2. Installation and first setup

1. Set up the VESC as a **onewheel** (follow onewheel tutorials, not bike tutorials). Complete **IMU calibration** and **motor calibration** first.
2. Put the bike on a stable stand with the **wheel off the ground**.
3. Install the Wheel-E package in VESC Tool.
4. Set these values (see the next three points).
5. Wheel-E Cfg / Specs: set **ADC1 Switch Voltage** and **ADC2 Switch Voltage** to `0` (disables the foot sensors).
6. App Cfg / General: set **App to Use** to `No App` (or `UART`).
7. Motor Cfg / General / Current: set **Motor Current Max** to a **low, safe value** while testing.
8. Open the Wheel-E Cfg / Bike page and adjust the settings in section 6 below.
9. Test everything on the stand before riding. Check that the throttle spins the wheel the right way and the brake works.

## 3. Riding: the basics

Wheel-E has three riding modes:

* **Throttle:** Normal riding on two wheels. Throttle accelerates, brake slows down.
* **Wheelie:** The bike balances on the rear wheel. You control speed by leaning, not by the throttle.
* **Cruise:** Holds a constant speed (on two wheels).

### Throttle and brake
* Twist the throttle to accelerate. 
* The brake always wins over the throttle: if the brake is pressed, the throttle is ignored.
* Braking has no effect when the bike is standing still.
* Optional **regen on release**: when you let go of the throttle, the bike can slow down gently and charge the battery. Disabled by default.
* Brake levers that are simple on/off switches can be softened by a short **ramp**, so braking doesn't jerk. (See the settings Wheel-E Cfg / Bike / Brake Ramp.)

## 4. Wheelie!

Wheelie modes and target angle can be set in the Control tab of the main Wheel-E user interface.

How you enter and leave a wheelie depends on the **Wheelie Mode**, the **Wheelie Button Mode**, and other settings available in the Wheel-E Cfg / Bike page under the **Wheelie** section.

### 4a. Balance mode
Balance mode uses a control loop (PID) to keep the bike at the target wheelie angle. This mode is similar to the control used in a self-balancing skateboard.

Enter and exit depend on **Wheelie Button Mode**:

* **None mode, enter:** automatic. Lift the front wheel until the bike nears the target angle.
* **None mode, exit:** press the brake.
* **Down mode, enter:** automatic, same as above.
* **Down mode, exit:** press the brake (instant) or press the button.
* **Hold mode, enter:** press and hold the button while rolling and leaning back.
* **Hold mode, exit:** release the button or press the brake (instant).

Good to know:
* **Example of auto entry:** target angle 25° and tolerance 4° means balance starts at about 21°.
* After exiting, you can't re-enter until the front wheel comes back down close to the ground.
* Pressing the brake always blocks entry.
* In **Hold** mode the bike must be rolling; pressing the button while stationary does nothing.
* In **Hold** mode, if you hold the button without leaning back, the bike will accelerate quickly trying to pop into a wheelie! Lean back to follow the rising angle.
* In wheelie, the **throttle does not drive the motor**. Leaning controls speed.
* Optionally, the throttle can raise or lower the wheelie angle slightly (see *Wheelie Throttle Angle*).
* Entry and exit can be instant or gradual (ramped). Gradual is gentler, instant is more direct. Use the *Wheelie Entry Rate* and *Wheelie Exit Rate* parameters to control this.
* If button mode **Down** or **Hold** mode is selected, hitting the brake will immediately exit the wheelie regardless of exit rate settings. No ramping!

### 4b. Anti-loop mode

Anti-loop is a simpler control logic. This is useful to practice manual wheelies with added safety to prevent looping backwards.

**NB:** Anti-loop will not apply negative torque when not rolling. Therefore it cannot prevent the bike from tipping backward at standstill, and it cannot wheelie backwards. Use the **Balance** mode if you want that functionality.

* The bike stays in normal **Throttle** mode at all times.
* As the front wheel rises toward the **Wheelie Target Pitch**, the throttle power fades out smoothly.
* If the front wheel rises even higher, the bike applies **reverse (braking) current** to push the nose back down. This works even with the throttle released and is limited by the **Brake Lever Strength** setting.
* The fade starts earlier if the front wheel is rising quickly.
* **Startup Pitch Tolerance** sets the width of the fade zone. Example: target 25° and tolerance 4° means full power below 21°, no power at 29°, and full reverse at 37°.

To use it, set **Wheel-E Cfg / Bike / Wheelie Mode** to **Anti-loop**.

### Switching modes with the button
Wheelie Button Mode set to Down or Hold, bike stationary:
* Double-click: **Balance**
* Triple-click: **Anti-loop**
* Press and hold for 1 second: **Off**

The motor beeps (Notification Audible Frequency/Strength in Wheel-E Cfg / Haptic Feedback) to confirm: 2 beeps, 3 beeps, or one long beep.

## 5. Cruise control

1. Ride in **Throttle** mode at the speed you want to hold.
2. Briefly press the **cruise button** (RX). The bike holds that speed.
3. Briefly press the cruise button again, or touch the **brake**, to exit.

Notes:
* Cruise only starts when the bike is moving.
* Cruise is not available while in wheelie mode.
* Cruise must be enabled in settings.
* **Horn:** hold the cruise button for 1 s or more and the motor beeps until you release it (no cruise toggle). Works in Throttle and Cruise. Set the strength with **Horn Strength** (Wheel-E Cfg / Haptic Feedback); `0` disables it.

## 6. Settings guide

All settings are under **Wheel-E Cfg** in VESC Tool. 

### Throttle and brake (Wheel-E Cfg / Bike)
* **Throttle Current Deadband** (`1.0` A): ignore tiny commands below this.
* **Brake Lever Strength** (`50` %): max brake force as % of the motor's brake current limit.
* **Brake Lever Ramp Time** (`0.2` s): softens an on/off brake lever. `0` = instant.
* **Throttle Ramp Time** (`0` s): softens throttle application. Release is always instant.
* **Regen Brake Strength** (`0` %): braking when throttle is released. `0` = off.
* **Throttle ADC Filter** (`0.1`): smooths throttle noise. Higher = smoother but slower.

### Throttle and brake wiring calibration (Wheel-E Cfg / Bike)
* **ADC1 Voltage Min / Center / Max** (`0.5` / `1.65` / `3.2` V): throttle voltage at rest, middle and full.
* **ADC1 Invert** (off): turn on if the throttle works backwards.
* **ADC2 Voltage Min / Max** (`0.5` / `3.2` V): brake voltage at rest and full.
* **ADC2 Invert** (off): turn on if the brake works backwards.

#### Calibration tips
Start with these voltages, and check the throttle/brake gauge in the main UI. 
- If you get a throttle reading larger than `0%` at rest, increase the ADC1 Voltage Min. 
- If you have to turn a lot to get to `1%` throttle, decrease the ADC1 Voltage Min.
- If you don't get `100%` at full throttle, decrease the ADC1 Voltage Max. 
- If you get a reading of `100%` at less than full throttle, increase the ADC1 Voltage Max.
- Put Center at the middle, or move it slightly up if you want a more sensitive throttle at low end. 

If you have an analog brake lever, follow the same procedure for ADC2. 
For a digital brake lever set the ADC2 min to `1.5` V and the ADC2 max to `2` V.

### Wheelie (Wheel-E Cfg / Bike, except where noted)
* **Wheelie Mode** (Balance): Off, Balance or Anti-loop.
* **Wheelie Target Pitch** (start at `25`°): the angle the bike balances at. Tune per bike.
* **Startup Pitch Tolerance** (Wheel-E Cfg / Startup, `2` to `6`°): how early the wheelie engages. Smaller = later.
* **Wheelie Button Mode** (None): None / Down / Hold (see section 4).
* **Wheelie Entry Rate** (`0` or `30` to `90` °/s): speed of rising into the wheelie. `0` = instant.
* **Wheelie Exit Rate** (`0` or `30` to `90` °/s): speed of coming down. `0` = instant.
* **Entry / Exit Rate Factor** (`0`): extra ramp speed per km/h.
* **Wheelie Throttle Angle** (`0`°): extra degrees the throttle adds to the angle in wheelie mode (-10 to +10). `0` = off.
* **Pitch Fault Cutoff** (Wheel-E Cfg / Stop, `60`°): **must be much higher than the wheelie angle**, or the bike will fault during a wheelie.

Non-zero entry/exit rates below 20 °/s are raised to 20 °/s.

### Cruise (Bike / Cruise control)
* **Enable Cruise Control** (on): required for cruise and the RX button.
* **Cruise KP** (`20.0`): raise if speed response is sluggish.
* **Cruise KI** (`5.0`): raise if the speed drifts on hills.
* **Horn Strength** (Wheel-E Cfg / Haptic Feedback, `3` V): audible beep strength while the cruise button is held 1 s or more; `0` = horn off. Uses the Notification Audible Frequency from the same tab.

### 2WD (Bike / Slave VESC)
* **CAN Forward ID** (`0`): CAN ID of the second VESC. `0` = off.

The second VESC must be on the same CAN bus. It is driven in Throttle and Cruise modes only, not in wheelie.

## 7. The display

The Wheel-E screen in VESC Tool is similar to Refloat, but shows a mini-bike and a throttle/brake gauge instead of the footpad.

### Control tab

The bottom of the Wheel-E screen has three tabs: **Tunes**, **Control** and **Data**. The **Control** tab lets you change the wheelie mode and angle quickly, without opening the settings pages.

* **Mode buttons:** **Balance** and **Anti-loop**.
* Tap a mode button to select that mode. The selected button turns blue and glows.
* Tap the selected button again to turn wheelie mode **Off**. Both buttons are then light gray.
* While one mode is selected, the other button is dark gray. Tap it to switch.
* **Wheelie angle slider:** Sets the Wheelie Target Pitch from 18° to 45° in 0.5° steps. Tap or drag it; the current value is shown on the right.
* The slider is greyed out and locked while the mode is Off.
* In Anti-loop mode, the slider angle is the center of the power-fade zone.

Changes are saved to the controller automatically.

## 8. Safety checklist

* Wear a helmet!
* Make sure the brake works before every ride.
* Start with low motor current and increase gradually.
* Test on a stand before every new setup change.
* Make sure the pitch fault cutoff is well above your wheelie angle.

## 9. Code documentation
[Wheel-E code modifications](doc/wheel-e_mods.md) This document describes the code changes made to Refloat to implement the Wheel-E functionality. It includes explanations of the new state machine logic, parameter handling, and UI changes.

[Refloat README](https://github.com/lukash/refloat/blob/main/README.md) This is the original README for the Refloat project, which provides an overview of the base code that Wheel-E is built upon. It includes setup instructions, functionality summaries, and documentation links for Refloat itself.

Releases and changelogs: <https://github.com/buestad/wheel-e/releases>

## 10. Credits
Wheel-E package author: Henrik Buestad

Refloat package author: Lukáš Hrázký

Original Float package authors: Mitch Lustig, Dado Mista, Nico Aleman

Special thanks to the members of the project discussion channel on Discord: [Vescify / Projects / Wheel-E](https://discord.com/channels/846794200308908065/1494378063352561704)
