; The 39-pin connector of VESC Maxim, Maxim+ and Pronto from a script on the
; motor controller. The package VL IO 39P has to run on the Express.

(def io-express -1)   ; CAN ID of the Express
(def io-cmds nil)     ; Commands for the Express: outputs 1 to 4 and the rate of io-stream
(def io-in nil)       ; The last state of the pins of the Express
(def io-in-time 0)    ; When it came
(def io-user-fn nil)  ; Function of the script for other events
(def io-state-fn nil) ; Function of the script for when a new state has come
(def io-servo-freq 0) ; PWM frequency on the servo pin, 0 when it is not used
(def io-swdio-in false) ; True when the SWDIO pin is set up as an input

@const-start

; Pins of the 39-pin connector and their bit in the two 16-bit numbers of the
; state: first the switch inputs, then the outputs
(def io-bits '(
        (11 . 11) (12 . 10) (13 . 0) (24 . 3) (25 . 2) (26 . 15) (37 . 6) (38 . 5) (39 . 12)
        (18 . 8) (19 . 9) (31 . 13) (32 . 14)
))

; Pins of the outputs and their number on the Express
(def io-outs '((18 . 0) (19 . 1) (31 . 2) (32 . 3)))

; The Express sends the state of its pins with ID 391. Returns true for that. With
; trap an error in a function of the script does not stop the thread for events.
(defun io-proc-sid (id data)
    (if (and (= id 391) (= (buflen data) 6) (= (bufget-u8 data 0) io-express)) {
            (setq io-in data)
            (setq io-in-time (systime))
            (if io-state-fn (trap (io-state-fn)))
            t
}))

; Give the function of the script that gets all events that are not used here
(defun io-set-handler (f) (setq io-user-fn f))

; Give the function of the script that is called each time a new state has come
(defun io-set-state-handler (f) (setq io-state-fn f))

(defun io-event-handler ()
    (loopwhile t
        (recv ((? event)
            (if (not (match event
                        ((event-can-sid . ((? id) . (? data))) (io-proc-sid id data))
                        (_ nil)
                ))
                (if io-user-fn (trap (io-user-fn event)))
        ))
)))

; Set the values of command n and send it once. All commands are repeated by the
; thread IO Outputs, so there is no need to wait and see if it arrives.
(defun io-send (n value freq) {
        (var cmd (ix io-cmds n))
        (bufset-u16 cmd 2 value)
        (bufset-u16 cmd 4 freq)
        (can-send-sid 390 cmd)
})

(defun io-clamp (x low high)
    (cond ((< x low) low) ((> x high) high) (t x))
)

; A switch input or an output on the Express, from the last state. The bits were
; read with pull-down and with pull-up, so a switch to 12 V reads 1 with both and
; one to GND 0. Byte 1 is 0 when the Express cannot read its inputs.
(defun io-state (pin side)
    (if (and io-in (= (bufget-u8 io-in 1) 1)) {
            (var bit (assoc io-bits pin))
            (var down (bits-dec-int (bufget-u16 io-in 2) bit 1))
            (var up (bits-dec-int (bufget-u16 io-in 4) bit 1))

            (match (if (assoc io-outs pin) 'high side)
                (high down)
                (low (- 1 up))
                (_ (if (or (= down 1) (= up 0)) 1 0))
            )
        }
        -1
))

; Optionally takes 'high or 'low, to only count a switch to 12 V or to GND
(defun io-read (pin)
    (match pin
        (9 (get-adc 0))
        (22 (get-adc 1))
        (2 {
                (if (not io-swdio-in) {
                        (gpio-configure 'pin-swdio 'pin-mode-in)
                        (sleep 0.001) ; Until the ADC has a new sample
                        (setq io-swdio-in true)
                })
                (get-adc 5)
        })
        (7 (get-temp-mot))
        (35 (get-ppm))

        (17 (hw-reg-v))
        (30 (hw-reg-v))
        (20 (hw-reg5-v)) ; Not on all controllers
        (33 (hw-reg5-v))

        ; These are pulled up, so they are 0 when a switch to GND is closed
        (8 (- 1 (gpio-read 'pin-hall1)))
        (21 (- 1 (gpio-read 'pin-hall2)))
        (34 (- 1 (gpio-read 'pin-hall3)))
        (1 {
                (gpio-configure 'pin-swclk 'pin-mode-in-pu)
                (- 1 (gpio-read 'pin-swclk))
        })

        (_ (io-state pin (rest-args 0)))
))

; Seconds since the last state came
(defun io-age () (if io-in (secs-since io-in-time) 1000000.0))

; Let the Express send its state rate times per second, 1 to 200, or 0 to stop.
; From about 140 it sends after every sample.
(defun io-stream (rate) (io-send 4 (to-i (io-clamp rate 0 200)) 0))

(defun io-pwm-express (pin freq duty)
    (io-send
        (assoc io-outs pin)
        (to-i (* (io-clamp duty 0.0 1.0) 10000))
        (to-i (io-clamp freq 10 8000))
))

; The servo pin has its PWM on the motor controller. It is only started again when
; the frequency changes.
(defun io-pwm-servo (freq duty)
    (if (= freq io-servo-freq)
        (pwm-set-duty duty)
        {
            (pwm-start freq duty)
            (setq io-servo-freq freq)
        }
))

(defun io-pwm (pin freq duty)
    (if (= pin 35)
        (io-pwm-servo freq duty)
        (io-pwm-express pin freq duty)
))

(defun io-write-gpio (gpio value) {
        (gpio-write gpio value)
        (gpio-configure gpio 'pin-mode-out)
})

(defun io-write (pin value) {
        (var on (if (> value 0) 1 0))
        (match pin
            (17 (set-aux 1 on))
            (30 (set-aux 1 on))
            (6 (set-aux 2 on))
            (20 (hw-reg5-en on)) ; Not on all controllers
            (33 (hw-reg5-en on))

            (1 (io-write-gpio 'pin-swclk on))
            (2 {
                    (setq io-swdio-in false)
                    (io-write-gpio 'pin-swdio on)
            })
            (35 {
                    (setq io-servo-freq 0)
                    (io-write-gpio 'pin-ppm on)
            })

            (_ (io-pwm-express pin 500 on))
        )
})

(defun io-init (express-id) {
        (setq io-express express-id)

        ; All outputs off and no stream
        (def io-cmds (map (fn (n) {
                    (var cmd (bufcreate 6))
                    (bufset-u8 cmd 0 express-id)
                    (bufset-u8 cmd 1 n)
                    (bufset-u16 cmd 4 500)
                    cmd
        }) '(1 2 3 4 5)))

        (set-aux 1 1) ; 12 V on, for the switches

        (event-register-handler (spawn "IO Events" 250 io-event-handler))
        (event-enable 'event-can-sid)

        ; Repeat each command 10 times per second, for lost frames and for when the
        ; Express starts later than this script or was restarted
        (loopwhile-thd ("IO Outputs" 150) t
            (loopforeach cmd io-cmds {
                    (can-send-sid 390 cmd)
                    (sleep 0.02)
        }))
})

@const-end
