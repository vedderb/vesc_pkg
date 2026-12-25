# IO 39P

The 39-pin connector of VESC Maxim, Maxim+ and Pronto from a script on the motor controller. The pins are addressed by their number on the connector, both those of the motor controller itself and those of the Express that is built in.

```clj
(io-stream 50)       ; The Express sends the state of its pins 50 times per second
(io-read 26)         ; 1 when the switch on pin 26 is closed
(io-write 18 1)      ; Output 1 on
(io-pwm 31 500 0.3)  ; Output 3 with 30 % duty at 500 Hz
```

## Setup

1. Press **Update Archive** on the VESC Packages page. VESC Tool only updates its packages and libraries then, so do this each time you start to develop something.
2. Install the package **VL IO 39P** on the Express. It is shown as a device of its own on the CAN-bus, with the hardware name STR365 IO. Nothing else has to be done there.
3. Load this library in the script on the motor controller, with the CAN ID of that Express:

```clj
(import "pkg@://vesc_packages/lib_io_39p/io_39p.vescpkg" 'io-39p)
(read-eval-program io-39p)

(io-init 2) ; 2 is the CAN ID of the Express
```

Both devices need firmware 7.00 or later.

With several of these controllers on one CAN-bus, each Express needs its own CAN ID, and each script uses the ID of the Express in its own controller.

## Functions

### io-init

```clj
(io-init express-id)
```

Turns on the 12 V on pins 17 and 30, which the switches use, turns outputs 1 to 4 and the stream off and starts the communication. It does not wait for the Express. If that starts later than the script, there is no need to call `io-init` again.

It registers the event handler of LispBM. If the script needs events too, use [io-set-handler](#io-set-handler).

### io-stream

```clj
(io-stream rate)
```

Let the Express send the state of its pins, 1 to 200 times per second. 0 stops it, and it is off after `io-init`. The state is sent directly after a sample, so that it is as new as possible. The time between two of them therefore varies by some ms, but on average the rate is right. There are about 140 samples per second, so with 200 the state is sent after every sample, which gives the shortest delay. The first state comes some ms after the call. It is only needed to read pins of the Express, not for its outputs or the pins of the motor controller.

### io-read

```clj
(io-read pin optSide)
```

Read a pin, see the table below for what it returns. It never waits: for the pins of the Express it uses the last state that came, so start that with `io-stream` first. It is -1 when nothing has come yet or the Express cannot read its inputs. When the Express stops it stays as it was, so check `io-age` too.

A switch can connect its pin to 12 V or to GND, and reads 1 when it is closed in both cases. If something else is connected to the same wire, such as a lamp, only one of them should count: `(io-read 13 'high)` is 1 only when the pin is connected to 12 V, and `(io-read 13 'low)` only when it is connected to GND.

### io-age

```clj
(io-age)
```

How many seconds ago the last state of the pins of the Express came. A very large number when nothing has come yet.

### io-set-state-handler

```clj
(io-set-state-handler function)
```

Call function each time a new state has come from the Express, which is as often as the rate of `io-stream`. This has less delay than reading the pins in a loop, as nothing has to wait for the next turn of the loop. The function has no arguments and reads the pins with `io-read`. `nil` removes it.

```clj
(def beam -1) ; Last state of the high beam switch, -1 is not known

(defun on-state () {
    (var new (io-read 39))
    (if (!= new beam) {
        (setq beam new)
        (io-write 18 (if (= new 1) 1 0))
    })
})

(io-init 2)
(io-set-state-handler on-state)
(io-stream 200)
```

- The function is not called when the Express stops. What has to be safe then also needs a loop that checks `io-age`.
- It runs in the same thread as the one of [io-set-handler](#io-set-handler), so it should not wait either. An error in it is printed and does not stop the library.
- The function should only write when something has changed, as in the example. Otherwise each state gives a CAN frame back.

### io-write

```clj
(io-write pin value)
```

Turn an output on (1) or off (0).

### io-pwm

```clj
(io-pwm pin freq duty)
```

Switch an output on and off with the frequency freq in Hz and the duty cycle duty, 0.0 to 1.0. Outputs 1 to 4 can have 10 to 8000 Hz, each with its own frequency. The servo pin can have 30 to 20000 Hz.

### io-set-handler

```clj
(io-set-handler function)
```

Call function with each event that the library does not use itself, see [events](#events-and-can-frames-in-the-script).

## Pins

What the pins are meant for is only a convention. A script can use them for anything that fits what they can do.

| Pin | Meant for | io-read | io-write | io-pwm |
|---|---|---|---|---|
| 11 | Right indicator switch | 1 when closed | | |
| 12 | Left indicator switch | 1 when closed | | |
| 13 | Hazard button | 1 when closed | | |
| 24 | Neutral or park switch | 1 when closed | | |
| 25 | Cruise button | 1 when closed | | |
| 26 | Sidestand switch | 1 when closed | | |
| 37 | Reverse switch | 1 when closed | | |
| 38 | Mode switch | 1 when closed | | |
| 39 | High beam switch | 1 when closed | | |
| 18, 19, 31, 32 | Output 1, 2, 3, 4 | 1 when there is voltage on it | Yes | Yes |
| 9, 22 | ADC1, ADC2 | Voltage in V | | |
| 7 | Motor temperature | Temperature in °C | | |
| 17, 30 | 12 V out, both together | Voltage in V | Yes | |
| 20, 33 | 5 V out, both together | Voltage in V (1) | Yes (2) | |
| 6 | AUX 2, switches to GND | | Yes | |
| 8, 21, 34 | Hall 1, 2, 3 | 1 when connected to GND | | |
| 35 | Servo input | Value of the PPM input, -1.0 to 1.0 | Yes | Yes |
| 1 | SWCLK | 1 when connected to GND | Yes | |
| 2 | SWDIO | Voltage in V | Yes | |

1. Not on the Pronto, and not on Maxim+ with PH in the hardware name.
2. Only on Maxim+ without PH in the hardware name.

Do not use pins 8, 21 and 34 for switches when a sensor of the motor is connected to them. Pins 1, 2 and 35 are signals of the processor with 3.3 V, so they cannot drive a load.

Pin 27 belongs to the Express and is not used, see the package VL IO 39P.

## Good to know

- **Reads do not wait.** They can be used in fast loops, and send nothing on the CAN-bus.
- **Writes do not wait either.** They are sent at once, and the library repeats all outputs and the rate of `io-stream` 10 times per second in a thread of its own. If a CAN frame is lost the output changes about 0.1 s later. A script only has to call `io-write` and `io-pwm` when something changes.
- **To see if the Express is there**, use `io-stream` and `io-age`. The writes do not tell.
- **Noise is filtered** on the switch inputs. The Express samples them all the time, about every 7 ms, and uses what at least two of the last three samples say. With `(io-stream 50)` a change is seen after about 22 ms on average and 40 ms at most, and with 200 after 16 ms and 25 ms.
- **The pins of the motor controller itself** are read and written directly, without waiting and without a filter.
- **When the Express stops** its pins read as they were last, and `io-age` goes up. Decide what is safe in that case, as in the [example](#example).
- **When the script stops** outputs 1 to 4 stay as they are, and the stream goes on. `io-init` turns both off, so they are off when the script starts again.
- **When the Express was restarted** or starts later than the script, it gets the outputs and the rate of `io-stream` within about 0.1 s.
- An output with PWM changes all the time, so `io-read` is not of use on it.

## Example

The left indicator blinks while its switch is closed, and the throttle does nothing while the sidestand is down.

```clj
(import "pkg@://vesc_packages/lib_io_39p/io_39p.vescpkg" 'io-39p)
(read-eval-program io-39p)

(io-init 2)    ; 2 is the CAN ID of the Express
(io-stream 50) ; It sends the state of its pins 50 times per second

(loopwhile-thd 150 t {
        (if (= (io-read 12) 1) {
                (io-write 19 1)
                (sleep 0.4)
        })
        (io-write 19 0)
        (sleep 0.4)
})

(loopwhile-thd 150 t {
        ; Also when it is not known: -1, or nothing from the Express for 0.2 s
        (if (or (!= (io-read 26) 0) (> (io-age) 0.2)) (app-disable-output 100))
        (sleep 0.01)
})
```

## Events and CAN frames in the script

LispBM has one event handler, and `io-init` registers it for the CAN frames of the library. Everything else that comes to it can go to a function in the script, which is given with `io-set-handler`:

```clj
(defun my-handler (event)
    (match event
        ((event-can-sid . ((? id) . (? data)))
            (if (= id 201) (print (list "Byte 0 is" (bufget-u8 data 0))))
        )
        ((event-data-rx . (? data)) (print data))
        (_ nil)
))

(io-init 2)
(io-set-handler my-handler)
(event-enable 'event-data-rx) ; Data from custom apps
```

The function gets each event as it would come to an event handler, and also the CAN frames with a standard ID that are not for the library. `io-init` has enabled `event-can-sid` already, and other events have to be enabled with `event-enable`.

- An error in the function is printed and does not stop the library.
- No CAN frames are handled for the library while the function runs. The function should not wait. If something takes long, let it send the event to a thread of its own with `send`.
- Do not use `event-register-handler` or `can-recv-sid` in the same script, as they take the CAN frames from the library.

## CAN frames

The library and the package use the standard IDs 390 and 391. The frames are described in the package VL IO 39P.
