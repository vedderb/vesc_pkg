(import "sat_lib/sat_lib.bin" 'sat-lib)
(load-native-lib sat-lib)

(defun send-nums (tag nums)
    (send-data (str-merge tag " " (str-join (map (fn (x) (str-from-n (to-float x) "%.6g")) nums) " ")))
)

; Comparisons with more than two arguments are not chained in LispBM
(defun busy () {
        (var state (car (ext-sat-state)))
        (and (> state 0) (< state 3))
})

; Every bin of every angle and polarity as (pt angle-index polarity bin id iq psi-d psi-q n), then each angle
; as (dir index angle target peak ramp drift-par drift-perp duty motion) and (info dt settle-time angles)
(defun send-results () {
        (var info (ext-sat-info))
        (var n-dirs (to-i (ix info 2)))
        (looprange j 0 n-dirs {
                (looprange pol 0 2
                    (looprange b 0 16 {
                            (var p (ext-sat-result j pol b))
                            (if p (send-nums "pt" (append (list j pol b) p)))
                    }))
                (send-nums "dir" (cons j (ext-sat-dir j)))
        })
        (send-nums "info" info)
})

; Aligns the rotor and runs current triangles at angles evenly from the q axis to the negative d axis,
; repeats times each. The current is at most current, and its d component at most current-d. With
; current-d at 0 only the q axis is measured.
(defun run (current current-d angles ramp-ms align repeats) {
        (var dirs (if (> current-d 0) angles 1))
        (var total (* repeats dirs))
        ; HFI would add its pulses to the open loop current, and with the direction inverted the angles
        ; are mirrored, which turns the flux across the current around. Neither matters at standstill, so
        ; both are switched off in the active configuration and set back at the end.
        (var sensor-mode (conf-get 'foc-sensor-mode))
        (var invert (conf-get 'm-invert-direction))
        (conf-set 'foc-sensor-mode 0)
        (conf-set 'm-invert-direction 0)
        ; The current controller lags with the time constant L / kp. Five of them leave under 1 % of the
        ; current.
        (var kp (conf-get 'foc-current-kp))
        (var settle-ms (if (> kp 0) (* 5e-3 (/ (conf-get 'foc-motor-l) kp)) 2.0))
        (if (ext-sat-start current current-d dirs ramp-ms align repeats settle-ms)
            {
                (sleep 0.05)
                (var shown -1)
                (loopwhile (busy) {
                        (var n (cdr (ext-sat-state)))
                        (if (not (= n shown)) {
                                (send-nums "run" (list n total))
                                (setq shown n)
                        })
                        (sleep 0.1)
                })
                (var state (car (ext-sat-state)))
                (send-results)
                (if (not (= state 3)) (send-nums "err" (list state)))
            }
            (send-nums "err" (list (car (ext-sat-state))))
        )
        (conf-set 'foc-sensor-mode sensor-mode)
        (conf-set 'm-invert-direction invert)
        (send-data "done")
})

(defun start (current current-d angles ramp-ms align repeats)
    (spawn run current current-d angles ramp-ms align repeats)
)

(defun stop () (ext-sat-stop))

(defun event-handler ()
    (loopwhile t
        (recv
            ((event-data-rx . (? data)) (trap (eval (read data))))
            (_ nil)
)))

(event-register-handler (spawn event-handler))
(event-enable 'event-data-rx)
