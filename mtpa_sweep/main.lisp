(import "mtpa_lib/mtpa_lib.bin" 'mtpa-lib)
(load-native-lib mtpa-lib)

(def stop-req nil)
(def hold-stop nil)
(def seq 0)
(def acked 0)

(defun ack (n) (setq acked n))

; Sends with a sequence number until the UI acknowledges it, as send-data loses data on a short link
; dropout. Gives up after 5 s, so that without the UI the run still ends and sets back the configuration.
(defun send-acked (str) {
        (setq seq (+ seq 1))
        (var tries 0)
        (loopwhile (and (< acked seq) (< tries 25)) {
                (send-data (str-merge (str-from-n seq) " " str))
                (var t0 (systime))
                (loopwhile (and (< acked seq) (< (secs-since t0) 0.2)) (sleep 0.01))
                (setq tries (+ tries 1))
        })
})

(defun send-nums (tag nums)
    (send-acked (str-merge tag " " (str-join (map (fn (x) (str-from-n (to-float x) "%.6g")) nums) " ")))
)

; Sends the points measured since sent and returns the new count
(defun send-new (cur sent) {
        (var points (cdr (ext-mtpa-state)))
        (looprange i sent points
            (send-nums "pt" (cons cur (ext-mtpa-result i)))
        )
        points
})

; Comparisons with more than two arguments are not chained in LispBM
(defun busy () {
        (var state (car (ext-mtpa-state)))
        (and (> state 0) (< state 3))
})

; Angle of the measured point with the highest torque
(defun best-angle () {
        (var best (ext-mtpa-result 0))
        (looprange i 1 (cdr (ext-mtpa-state)) {
                (var p (ext-mtpa-result i))
                (if (> (ix p 5) (ix best 5)) (setq best p))
        })
        (ix best 0)
})

; Holds the speed with the load motor over CAN for the whole run, ramped up as a step was violent
(defun hold-speed (load erpm) {
        (var t0 (systime))
        (loopwhile (not hold-stop) {
                (canset-rpm load (* erpm (min 1.0 (/ (secs-since t0) 3.0))))
                (sleep 0.05)
        })
        (canset-current load 0)
})

; Sweeps the current angle at each of the currents, or with search steps from a-start towards the
; maximum torque, sending the points as they are measured. The search at the next current starts at
; the maximum of the previous one, as the MTPA angle rises with the current. The flux linkage is
; measured once while coasting after the first sweep, as the zero current point. With load at a CAN
; ID of 0 or more, the motor there holds the speed, and at -2 an external dyno holds it.
(defun run (currents a-start erpm a-end a-step pairs pulse-ms search load) {
        (setq stop-req nil)
        (setq hold-stop nil)
        ; Above the sensorless ERPM the encoder and Hall modes switch to the observer, which turns its frame
        ; so that psi-q is its own inductance times iq. The fluxes would then show the observer and not the
        ; motor, so both thresholds are raised above the speed for the run and set back at the end.
        (var sl (conf-get 'foc-sl-erpm))
        (var sl-start (conf-get 'foc-sl-erpm-start))
        (conf-set 'foc-sl-erpm (+ sl (* 2 (abs erpm))))
        (conf-set 'foc-sl-erpm-start (+ sl-start (* 2 (abs erpm))))
        (if (>= load 0) (spawn hold-speed load erpm))
        ; The library takes the speed from the position, which is the encoder angle with an encoder and
        ; else the electrical angle
        (var pos-scale (if (= (conf-get 'm-sensor-port-mode) 0) 1 (conf-get 'foc-encoder-ratio)))
        (var start a-start)
        (var ind 0)
        (var ok t)
        (loopwhile (and ok (not stop-req) (< ind (length currents))) {
                (var cur (ix currents ind))
                (send-nums "cur" (list ind cur))
                (ext-mtpa-start cur erpm start a-end a-step pairs pulse-ms search (not (= load -1)) pos-scale)
                (sleep 0.05)
                (var sent 0)
                (loopwhile (busy) {
                        (setq sent (send-new cur sent))
                        (sleep 0.1)
                })
                (var state (car (ext-mtpa-state)))
                ; Before the last points, as the motor slows down while coasting and the sends can wait for the UI
                (if (and (= state 3) (= ind 0) (= load -1)) {
                        (sleep 0.02)
                        (send-nums "lambda" (list (/ (abs (get-vq)) (abs (* (get-rpm) 0.10472)))))
                })
                (send-new cur sent)
                (if (and search (= state 3)) (setq start (best-angle)))
                (if (not (= state 3)) {
                        (send-nums "err" (list state))
                        (setq ok nil)
                })
                (setq ind (+ ind 1))
        })
        (setq hold-stop t)
        (conf-set 'foc-sl-erpm sl)
        (conf-set 'foc-sl-erpm-start sl-start)
        (send-acked "done")
})

(defun start (currents a-start erpm a-end a-step pairs pulse-ms search load)
    (spawn run currents a-start erpm a-end a-step pairs pulse-ms search load)
)

(defun stop () {
        (setq stop-req t)
        (ext-mtpa-stop)
})

(defun event-handler ()
    (loopwhile t
        (recv
            ((event-data-rx . (? data)) (trap (eval (read data))))
            (_ nil)
)))

(event-register-handler (spawn event-handler))
(event-enable 'event-data-rx)
