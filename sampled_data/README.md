# Sampled Data

Takes the samples for the Sampled Data page of VESC Tool: the phase currents and voltages, the motor current and the motor phase at the rate of the control loop. The firmware no longer keeps a buffer for them, so that its RAM goes to lisp memory instead, and needs this package for the Sampled Data page.

## Usage

Install the package, then use the Sampled Data page as before. All modes work: Now, Start, the trigger modes on start and on fault, with and without sending, Get Last and the raw samples.

## Memory

The samples take lisp memory while the package samples: 16 bytes per sample, or 16 kB for the trigger modes, which keep a ring of 1000 samples. The memory is taken when sampling starts and kept until the next start, so that Get Last and the samples that VESC Tool asks for again still have it. Stop frees it. Sampling does not start when the lisp memory has no room for the samples, and the REPL says so.

## Notes

* The package samples in the PWM callback of the firmware, which only one package can use at a time. Do not sample while another package that uses it, such as MTPA and Saturation, runs.
* The package takes the commands that the firmware does not handle, which only one package can do at a time.
* Requires firmware that leaves the sampling to a package. Older firmware takes the samples itself, and the package does not load there.
