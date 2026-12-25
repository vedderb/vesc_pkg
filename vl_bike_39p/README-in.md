# VL Bike 39P

This is the bike package for VESC Labs controllers with the 39-pin connector. These controllers include the Maxim 120, Maxim 150, Maxim+ 120, Maxim+ 150 and Pronto.

The package implements the default functions on the 39-pin connector and communications with VESC Labs displays such as the Dash35B. It also has drive modes and logging.

It does all that the package Dash ESC does for the displays, so do not install both.

## Installation

The controller has a VESC Express built in, which is shown as a device of its own on the CAN-bus with the hardware name STR365 IO. It reads the switches and controls the lights.

1. Install the package **VL IO 39P** on STR365 IO.
2. Install this package on the motor controller.
3. Open **VL Bike**. If it says that nothing comes from the Express, check the CAN ID under **Settings**.

There is no throttle until the Express has answered and the sidestand is up. If the Express stops answering later, the last state of the switches is used, so that the throttle does not disappear while riding.

## Motor setup

Set up the motor and the battery before you install this package. To set up the motor again later:

1. Turn on **Suspend drive modes** under **Modes**. The limits of the drive mode end up in the motor configuration otherwise.
2. Set up the motor. If you installed another package for that, install this one again afterwards. The settings are kept.
3. Turn the power off and on, so that the script reads the new limits.

## Update from VL Bike 39P STM and VL Bike 39P ESP

These two packages are now this one. Do the installation above, where VL IO 39P replaces VL Bike 39P ESP on the Express. The settings of the throttle and the brake are kept. The configuration of IPM motors is no longer part of the package, as the motor is set up before it is installed. The two settings of the indicators have to be made again if they were changed, as they were stored on the Express.

## Drive modes

The display selects reverse, neutral or one of three modes for driving. The highest speed, the motor current and the brake current of each one are set under **Modes**. The currents are a part of those in the motor configuration. Other motor controllers on the CAN-bus get the same limits. There is never any throttle in neutral.

The limits of a drive mode take the place of those in the motor configuration while it is used. Turn on **Suspend drive modes** before you detect a motor or write the motor configuration in VESC Tool, as the limits of the drive mode are used and stored otherwise. The displays show SERVICE meanwhile. The drive modes are back when it is turned off, and after each power cycle.

The limits of the motor configuration are read when the power comes on. If you change them later, press **Save Limits** while the drive modes are suspended. They are also used when no display has been there for five seconds and the motorcycle stands still.

If the motor configuration cannot be that of a real motor, the drive modes are suspended by themselves and the displays show MOTOR CONFIG BAD. Detect the motor and then select another drive mode.

## Logging

The log is started and stopped under **Log** or with a button on the display, and it can start each time the power comes on. It is saved on the SD-card of an Express, which is the one that is built in unless another CAN ID is set. The log is closed when the display or the controller is about to turn off the power.

## Pins

| Pin | Function |
|---|---|
| 9 | Throttle, ADC1. Not used when the lever of the display is set as the throttle. |
| 22 | Regenerative brake, ADC2. Not used when the lever of the display is the brake. |
| 12 | Left indicator switch, to 12 V |
| 11 | Right indicator switch, to 12 V |
| 39 | High beam switch, to 12 V |
| 26 | Sidestand switch, to 12 V when the sidestand is down |
| 13 | Hazard button, to GND. Every press turns the hazard lights on or off. |
| 25 | Brake switch, to GND |
| 18 | Light, turned on by the display |
| 19 | Left indicator light |
| 31 | Right indicator light |
| 32 | Brake light |
