# VL IO 39P

Gives scripts on the motor controller access to the switch inputs and outputs of the 39-pin connector on VESC Maxim, Maxim+ and Pronto. Those pins belong to the Express that is built in, so this package goes on the Express. It is shown as a device of its own on the CAN-bus, with the hardware name STR365 IO.

Install it and leave the Express alone. On the motor controller the library **IO 39P** does the rest. Press **Update Archive** on the VESC Packages page before you start to develop, as VESC Tool only updates its libraries then:

```clj
(import "pkg@://vesc_packages/lib_io_39p/io_39p.vescpkg" 'io-39p)
(read-eval-program io-39p)

(io-init 2)    ; 2 is the CAN ID of the Express
(io-stream 50) ; It sends the state of its pins 50 times per second

(io-write 18 1)      ; Output 1 on
(sleep 0.1)          ; Until the first state has come
(print (io-read 26)) ; The switch on pin 26 of the connector
```

Both devices need firmware 7.00 or later.

## What it does

- It reads the nine switch inputs all the time, both to 12 V and to GND. A sample takes about 7 ms, and what at least two of the last three say is used, as there is almost always noise on the wires.
- It switches outputs 1 to 4, each with its own PWM frequency and duty cycle.
- It sends the state of the inputs at the rate that the motor controller sets, directly after a sample. That is off until then.
- The outputs are off when it starts, and stay as they were last set when no more commands come.

It uses the I2C and all four PWM channels of the Express. A package that is already installed there, such as the former VL Bike 39P ESP, is replaced when this one is installed.

## Your own code on the Express

To run something of your own on the Express too, use this package as a library in your script instead of installing it:

```clj
(import "pkg::io-39p-esp@://vesc_packages/vl_io_39p/vl_io_39p.vescpkg" 'io-39p-esp)
(read-eval-program io-39p-esp)

(io-start) ; Does all that the package does

; Your own code here. This prints 1 while pin 26 of the connector has 12 V.
(loopwhile-thd 150 t {
        (print (bits-dec-int io-inputs 31 1))
        (sleep 0.5)
})
```

`io-inputs` has the inputs after the filter, as in bytes 2 to 5 of the state [below](#can-frames), so the bits for 12 V are 16 higher than in the table there. Outputs 1 to 4 should only be set from the motor controller.

### Events

LispBM has one event handler, and `io-start` registers it for the CAN frames of the package. Everything else that comes to it can go to a function in the script, which is given with `io-set-handler`:

```clj
(defun my-handler (event)
    (match event
        ((event-can-sid . ((? id) . (? data)))
            (if (= id 201) (print (list "Byte 0 is" (bufget-u8 data 0))))
        )
        ((event-data-rx . (? data)) (print data))
        (_ nil)
))

(io-start)
(io-set-handler my-handler)
(event-enable 'event-data-rx) ; Data from custom apps
```

The function gets each event as it would come to an event handler, and also the CAN frames with a standard ID that are not for the package. `io-start` has enabled `event-can-sid` already, and other events have to be enabled with `event-enable`.

- An error in the function is printed and does not stop the package.
- No CAN frames are handled for the package while the function runs. The function should not wait. If something takes long, let it send the event to a thread of its own with `send`.
- Do not use `event-register-handler` or `can-recv-sid` in the same script, as they take the CAN frames from the package.

## CAN frames

All frames have a standard ID, and the highest byte of each number comes first.

**Command, ID 390**, 6 bytes from the motor controller. There is no answer, so the library repeats each of them 10 times per second:

| Byte | Content |
|---|---|
| 0 | CAN ID of the Express |
| 1 | 1 to 4 to set that output, 5 to set the rate of the state |
| 2-3 | Duty cycle of the output, 0 to 10000, or the rate in Hz, 1 to 200, or 0 for off. From about 140 the state is sent after every sample. |
| 4-5 | PWM frequency of the output in Hz, 10 to 8000. Not used for the rate. |

**State, ID 391**, 6 bytes from the Express at the rate that was set. Other devices on the bus can use it too:

| Byte | Content |
|---|---|
| 0 | CAN ID of the Express |
| 1 | 1 when the inputs were read in the last 0.2 s, otherwise 0 |
| 2-3 | The inputs when they are pulled down: 1 is 12 V on the pin |
| 4-5 | The inputs when they are pulled up: 0 is GND on the pin |

The inputs are bits, and bit 0 is the lowest one. Outputs 1 to 4 are there too, to see if there is voltage on them.

| Bit | 0 | 2 | 3 | 5 | 6 | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Pin of the connector | 13 | 25 | 24 | 38 | 37 | 18 | 19 | 12 | 11 | 39 | 31 | 32 | 26 |
