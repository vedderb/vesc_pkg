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
(def alive-at (systime))

(defun alive () {
        (setq alive-at (systime))
        (ext-cal-alive)
})

(defun ack (n) {
        (setq acked n)
        (alive)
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
        (alive)
        (setq stop-req nil)
        (spawn run op dead-time-us)
})

(defun stop () {
        (setq stop-req t)
        (ext-cal-stop)
})

; The limits of the hardware, which firmware without limits has here as well
(def i-hw (conf-get 'l-current-max 2))
(def in-hw (list (conf-get 'l-in-current-min 2) (conf-get 'l-in-current-max 2)))

; The resistance of the motor temperature sensor and the temperature of the configured type, for the UI to
; read the sensor as each type, the input voltage for the number of cells and the limits of the input current
(defun temp-info () (send-nums "temp" (append (list (get-temp-mot-res) (get-temp-mot) (get-vin)) in-hw)))

; The heating test: turns a current in open loop and measures how fast the winding heats from the rise of its
; resistance. The copper loss goes with the square of the current, so that gives the motor current limit.

(defun min (a b) (if (< a b) a b))
(defun max (a b) (if (> a b) a b))

; Current that the test asks for now
(def heat-i 0.0)

; The code that ends the test, as those of the calibrations, or 0
(defun heat-code ()
    (cond
        (stop-req 1)
        ((> (secs-since alive-at) 1.0) 14)
        ((not (= (get-fault) 0)) 11)
        (t 0)
))

; Turns current i for secs and returns the current and the resistance, or nil without a current. The averages are
; taken in each step, as the realtime data of VESC Tool resets them too and then only shortens a step. The
; voltage is that along the current, as MTPA turns the current off the q axis.
(defun heat-drive (i secs) {
        (var t0 (systime))
        (var n 0)
        (var i2-sum 0.0)
        (var p-sum 0.0)
        (loopwhile (and (< (secs-since t0) secs) (= (heat-code) 0)) {
                (app-disable-output 500)
                (setq heat-i (min i (+ heat-i (* 0.05 i))))
                ; Whole turns in a second, so that the phases heat evenly and the ripple of a turn averages out
                (foc-openloop heat-i 120)
                (sleep 0.02)
                (var id (get-id 1))
                (var iq (get-iq 1))
                (var i2 (+ (* id id) (* iq iq)))
                (var p (+ (* id (get-vd 1)) (* iq (get-vq 1))))
                ; Right after a reset they are not a number, which is not larger than anything
                (if (and (> i2 0.0) (> p 0.0)) {
                        (setq n (+ n 1))
                        (setq i2-sum (+ i2-sum i2))
                        (setq p-sum (+ p-sum p))
                })
        })
        (if (> n 0) (list (sqrt (/ i2-sum n)) (/ p-sum i2-sum)) nil)
})

(defun heat-tell (i rise) (send-data (nums-str "hot" (list i rise))))

; Heats with current i. Returns whether the resistance rose clearly, the rate in K/s, the current, the resistance,
; the rate of the motor temperature sensor and the rise in K. It is not clear when i is too low or while a heavy
; rotor still swings, and then the rate is the most that it can be.
(defun heat-stage (i is-last) {
        (var t0 (systime))
        (heat-drive i 2.0)
        (var m (list i 0.0))
        (var n 0)
        (var r0 0.0)
        (var y 0.0)
        (var temp0 (get-temp-mot))
        (var sb 0.0)
        (var sy 0.0)
        (var sbb 0.0)
        (var sby 0.0)
        (var syy 0.0)
        (var st 0.0)
        (var sbt 0.0)
        (var slope 0.0)
        (var err 1.0)
        (var slope-temp 0.0)
        ; Up to 4 %, which is 10 K
        (loopwhile (and m (= (heat-code) 0) (< n 20) (< y 0.04)
                (or (< n 8) (and (< slope (* 30.0 err)) (or is-last (> slope (* 10.0 err))))))
            {
                (setq m (heat-drive i 1.0))
                (if m {
                        (if (= n 0) (setq r0 (ix m 1)))
                        (setq n (+ n 1))
                        (setq y (- (/ (ix m 1) r0) 1.0))
                        ; What a steady loss has heated by the middle of the reading, less what the winding passes
                        ; on to the iron in 40 s as foc_temp.c of the firmware has it. So the slope is that of the
                        ; start.
                        (var b (* 40.0 (- 1.0 (exp (/ (- 0.5 (secs-since t0)) 40.0)))))
                        (var temp (- (get-temp-mot) temp0))
                        (setq sb (+ sb b))
                        (setq sy (+ sy y))
                        (setq sbb (+ sbb (* b b)))
                        (setq sby (+ sby (* b y)))
                        (setq syy (+ syy (* y y)))
                        (setq st (+ st temp))
                        (setq sbt (+ sbt (* b temp)))
                        (if (> n 2) {
                                (var var-b (- sbb (/ (* sb sb) n)))
                                (var cov (- sby (/ (* sb sy) n)))
                                (setq slope (/ cov var-b))
                                (setq err (sqrt (/ (max 0.0 (- syy (/ (* sy sy) n) (* slope cov))) (* var-b (- n 2)))))
                                (setq slope-temp (/ (- sbt (/ (* sb st) n)) var-b))
                        })
                        (heat-tell (ix m 0) (/ y 0.00393))
                })
        })
        (var clear (and m (> n 2) (> slope (* 10.0 err))))
        (list clear (/ (if clear slope (+ (max 0.0 slope) (* 5.0 err))) 0.00393) (if m (ix m 0) i) r0 slope-temp
            (/ y 0.00393))
})

; Starts at a quarter of the loss that the motor was detected with and takes four times as much until the
; resistance rises clearly. Sends (heat code largest-current clear rate current resistance sensor-rate rise).
(defun heat-run () {
        (setq run-nr (+ run-nr 1))
        (var nr run-nr)
        (var i-old (conf-get 'l-current-max))
        (var abs-old (conf-get 'l-abs-current-max))
        (var top (* 0.8 i-hw))
        ; Only until the next boot, so that a lost connection leaves the limits of the detection
        (conf-set 'l-current-max top)
        (conf-set 'l-abs-current-max (min (* 1.5 top) (conf-get 'l-abs-current-max 2)))
        (setq heat-i 0.0)
        (var i (min (* 0.5 i-old) top))
        (var res (heat-stage i (= i top)))
        (loopwhile (and (= (heat-code) 0) (not (ix res 0)) (< i top)) {
                (setq i (min (* 2.0 i) top))
                (setq res (heat-stage i (= i top)))
        })
        (var code (heat-code))
        (set-current 0)
        (conf-set 'l-current-max i-old)
        (conf-set 'l-abs-current-max abs-old)
        ; The detection that follows takes the winding for as cold as the sensor or the board
        (var t0 (systime))
        (var left (ix res 5))
        (loopwhile (and (= code 0) (> left 2.0)) {
                (heat-tell 0.0 left)
                (sleep 0.5)
                (setq left (* (ix res 5) (exp (/ (secs-since t0) -40.0))))
                (setq code (heat-code))
        })
        (send-acked nr (nums-str "heat" (append (list code i-hw (if (ix res 0) 1 0)) (rest res))))
})

(defun start-heat () {
        (alive)
        (setq stop-req nil)
        (spawn heat-run)
})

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
