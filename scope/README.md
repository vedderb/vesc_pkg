# Oscilloscope

Live oscilloscope of the phase currents and phase voltages, sampled at the rate of the control loop. It triggers on the electrical position of the motor, so that the waveforms stand still while the motor runs.

## Usage

Press Run. Each frame is requested when the previous one has arrived, so the scope updates as fast as the link allows. Single takes one frame and stops.

* **Channels:** the currents and the voltages of phase A, B and C, in a plot each. Only the selected channels are sent. The voltages are shown from the mean of the three phases, or from ground. The currents can also be shown raw, in ADC counts less their offsets.
* **Time:** the time per division of the ten divisions, and the number of points. Longer times take every n-th sample.
* **Trigger on position +:** the frame starts when the electrical position passes the angle forwards, with the part before the trigger in front of it. The trigger is placed between the samples, so that the waveform does not jitter. Auto runs free when no trigger comes within two frame lengths, such as at standstill, Normal waits for the trigger and Free run never waits.
* **Link use:** below 100 % the scope pauses after each frame, so that sending the frames takes that share of the time and the link has room for other data, such as the realtime data or CAN forwarding.

The vertical scales follow the peaks of the frames.

## Memory

The samples take lisp memory while the scope runs: 12 bytes per point, or 12 kB at 1000 points. Stop frees it, and the package frees it when no request has come for 5 s.

## Notes

* The package samples in the PWM callback of the firmware, which only one package can use at a time.
* The package takes the custom app data of native libs, which only one package can do at a time.
* Requires firmware with the raw phase samples for packages.
