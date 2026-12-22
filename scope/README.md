# Oscilloscope

Live oscilloscope of the phase currents, the phase voltages, the input voltage, ADC 1 to 3 and the sin/cos encoder inputs, sampled at the rate of the control loop. It triggers on the electrical position of the motor, so that the waveforms stand still while the motor runs, or on an edge of the ADC.

## Usage

Press Run. Each frame is requested when the previous one has arrived, so the scope updates as fast as the link allows. Single takes one frame and stops.

* **Channels:** the currents and the voltages of phase A, B and C, the input voltage with the phase voltages, and the voltages of ADC 1, 2 and 3 and of the sin and cos inputs of the encoder, in a plot for each group. Only the selected channels are stored and sent. The phase voltages are shown from their mean, or from ground, and the input voltage from ground. The input voltage is not filtered, so that it shows the ripple. The currents can also be shown raw, in ADC counts less their offsets. The ADC plot has a fixed scale, 0.5 V/div by default for the range of the ADC, or scales to its signals.
* **Time:** the time per division of the ten divisions, and the number of points. Longer times take every n-th sample. With the samples shown as points, hovering over a point, or tapping it on a phone, shows the time and the values of that sample.
* **Cursors:** Time adds two vertical cursors and Value two horizontal ones, in the plot of the first group. Drag them to move them; dragging a value cursor into another plot moves the pair there. The plot shows the time between the time cursors with its frequency, and the difference between the value cursors.
* **Trigger:** the frame starts at the trigger, with the part before the trigger in front of it. The source is the electrical position passing the angle forwards or backwards, or ADC 1 to 3, sin or cos passing the level rising or falling. The scope opens on the position, and an ADC source shows its channel. The ADC has to come from 20 mV beyond the level, so that its noise does not trigger. The level shows as a line across the ADC plot while it changes. The trigger is placed between the samples, so that the waveform does not jitter. Auto runs free when no trigger comes within two frame lengths, such as at standstill, Normal waits for the trigger and Free run never waits. While the scope waits for the trigger, changes to it apply at once.
* **Link use:** below 100 % the scope pauses after each frame, so that sending the frames takes that share of the time and the link has room for other data, such as the realtime data or CAN forwarding. The default is 80 %.

The vertical scales follow the peaks of the frames.

## Memory

The samples take lisp memory while the scope runs: 2 bytes for each channel of a point, or 12 kB at 1000 points with the six phase channels and 24 kB with all twelve. Stop frees it, and the package frees it when no request has come for 5 s.

## Notes

* The package samples in the PWM callback of the firmware, which only one package can use at a time.
* The package takes the custom app data of native libs, which only one package can do at a time.
* Requires firmware with the raw phase samples, the raw input voltage and ADC 3, sin and cos for packages. Hardware without ADC 3 gives ADC 1, as `get-adc` does, and hardware without inputs of its own for the encoder gives ADC 1 and 2 for sin and cos.
