; Free-shaft calibrations of LC-HFI and of the saturated flux observer. The native lib drives the bridge
; through the raw drive of the firmware, which keeps the protection, and this script passes the motor
; configuration to it and the results to the UI.
(import "cal_lib/cal_lib.bin" 'cal-lib)
(load-native-lib cal-lib)

(def seq 0)
(def acked 0)
; Number of the latest run. The thread of an earlier run may still wait or repeat its last message when the
; next one starts, and then stops, so that it neither reports the next run nor ends it for the UI.
(def run-nr 0)

; Every message of the UI shows that it is still there. The calibration stops within a second of the last.
(defun alive () (ext-cal-alive))

(defun ack (n) {
        (setq acked n)
        (ext-cal-alive)
})

; Sends with a sequence number until the UI acknowledges it, as send-data loses data on a short link
; dropout. Gives up after 5 s, by when the calibration has stopped without the UI, or when a run after nr
; has started.
(defun send-acked (nr str) {
        (setq seq (+ seq 1))
        (var tries 0)
        (loopwhile (and (= nr run-nr) (< acked seq) (< tries 25)) {
                (send-data (str-merge (str-from-n seq) " " str))
                (var t0 (systime))
                (loopwhile (and (= nr run-nr) (< acked seq) (< (secs-since t0) 0.2)) (sleep 0.01))
                (setq tries (+ tries 1))
        })
})

(defun nums-str (tag nums)
    (str-merge tag " " (str-join (map (fn (x) (str-from-n (to-float x) "%.6g")) nums) " "))
)

(defun send-nums (tag nums) (send-data (nums-str tag nums)))

; Comparisons with more than two arguments are not chained in LispBM
(defun busy () {
        (var state (to-i (ix (ext-cal-state) 0)))
        (and (> state 0) (< state 3))
})

; The current of each try as a part of the motor current limits. A failed calibration is tried again at the
; full current, as a motor that was not at rest or a late interrupt can fail it once, and then lower, as the
; rotor turns less and the input voltage swings less there.
(def scales '(1.0 1.0 0.75 0.5))

; Stop asked for, also between the tries
(def stop-req nil)

; Done, stopped, a configuration that does not allow it, no raw drive and a lost UI come out the same on another try
(defun retry (code) (not (or (= code 0) (= code 1) (= code 7) (= code 13) (= code 14))))

; op is 1 for LC-HFI, 2 for the flux observer and 3 for the saturation model. conf-get has no dead time,
; so the UI sends it.
(defun cal-start (op dead-time-us scale)
    (ext-cal-start op (conf-get 'motor-type) (conf-get 'foc-f-zv) (conf-get 'foc-motor-l)
        (conf-get 'foc-motor-ld-lq-diff) (conf-get 'foc-motor-r) (conf-get 'foc-motor-flux-linkage)
        (conf-get 'foc-current-kp) (conf-get 'foc-current-ki) (conf-get 'foc-mag-vd-max)
        (conf-get 'l-max-duty) (conf-get 'l-current-max) (* scale (conf-get 'l-current-max-scale))
        (conf-get 'l-current-min) (* scale (conf-get 'l-current-min-scale)) (conf-get 'l-abs-current-max)
        dead-time-us)
)

; Sends (run progress try scale) as the calibration goes on, and returns its code
(defun follow (nr try) {
        (sleep 0.05)
        (var shown -1)
        (loopwhile (and (= nr run-nr) (busy)) {
                (var progress (ix (ext-cal-state) 3))
                (if (not (= progress shown)) {
                        (send-acked nr (nums-str "run" (list progress try (ix scales try))))
                        (setq shown progress)
                })
                (sleep 0.1)
        })
        (to-i (ix (ext-cal-state) 1))
})

; Sends (end state code op try scale) after the last try
(defun run (op dead-time-us)
    (if (cal-start op dead-time-us 1.0)
        {
            (setq run-nr (+ run-nr 1))
            (var nr run-nr)
            (var try 0)
            (var code (follow nr 0))
            (loopwhile (and (= nr run-nr) (not stop-req) (retry code) (< (+ try 1) (length scales))) {
                    (setq try (+ try 1))
                    ; Leaves the rotor time to come to rest
                    (sleep 1.0)
                    (setq code (if (and (not stop-req) (cal-start op dead-time-us (ix scales try))) (follow nr try) 1))
            })
            (send-acked nr (nums-str "end" (list (ix (ext-cal-state) 0) (if (and stop-req (retry code)) 1 code) op try (ix scales try))))
        }
        (send-acked run-nr "busy")
))

(defun start (op dead-time-us) {
        (ext-cal-alive)
        (setq stop-req nil)
        (spawn run op dead-time-us)
})

(defun stop () {
        (setq stop-req t)
        (ext-cal-stop)
})

; The resistance of the motor temperature sensor and the temperature of the configured type, for the UI to
; read the sensor as each type
(defun temp-info () (send-nums "temp" (list (get-temp-mot-res) (get-temp-mot))))

; Item k of the results. The UI fetches them one at a time and asks again when an answer is lost. First
; (res k ...) with ext-cal-result, then (pt k ...) with each point of ext-cal-point, and last (fin k).
(defun send-item (k) {
        (var v (if (= k 0) (ext-cal-result) (ext-cal-point (- k 1))))
        (send-nums (cond ((= k 0) "res") (v "pt") (t "fin")) (cons k v))
})

(defun event-handler ()
    (loopwhile t
        (recv
            ((event-data-rx . (? data)) (trap (eval (read data))))
            (_ nil)
)))

(event-register-handler (spawn event-handler))
(event-enable 'event-data-rx)
