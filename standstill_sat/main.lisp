(import "sat_lib/sat_lib.bin" 'sat-lib)
(load-native-lib sat-lib)

(def seq 0)
(def acked 0)

(defun ack (n) (setq acked n))

; Sends with a sequence number until the UI acknowledges it, as send-data loses data on a short link
; dropout. Gives up after 5 s, so that without the UI the run still ends and sets back the configuration.
; Only for the run: the result items answer requests in the event handler, which also takes the acknowledges.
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

(defun nums-str (tag nums)
    (str-merge tag " " (str-join (map (fn (x) (str-from-n (to-float x) "%.6g")) nums) " "))
)

(defun send-nums (tag nums) (send-data (nums-str tag nums)))

; Comparisons with more than two arguments are not chained in LispBM. 4 waits for the rotor to be locked.
(defun busy () {
        (var state (car (ext-sat-state)))
        (or (= state 4) (and (> state 0) (< state 3)))
})

; Item k of the results. The UI fetches them one at a time and asks again when an answer is lost, as the link
; drops messages that come faster than it sends. First every bin of every angle and polarity as
; (pt k angle-index polarity bin id iq psi-d psi-q n raw-psi-d raw-psi-q), without the values when the bin has no
; data, then each angle as (dir k index angle target peak ramp drift-par drift-perp duty motion swing),
; (info k dt settle-time angles k-motion trace-length order repeats-logged locked why why-a why-b why-c), the
; trace of the first run on
; the q axis as (tr k time ref i-par i-perp psi-par disp), the polarity difference on the q axis of each repeat as
; (rep k position order side psi-d...) and last (end k).
(defun n-items () {
        (var info (ext-sat-info))
        (+ (* (to-i (ix info 2)) 33) (to-i (ix info 4)) (to-i (ix info 6)) 2)
})

(defun send-item (k) {
        (var info (ext-sat-info))
        (var n-dirs (to-i (ix info 2)))
        (var n-pts (* n-dirs 32))
        (cond
            ((< k n-pts) {
                    (var j (/ k 32))
                    (var pol (mod (/ k 16) 2))
                    (var b (mod k 16))
                    (send-nums "pt" (append (list k j pol b) (ext-sat-result j pol b)))
            })
            ((< k (+ n-pts n-dirs)) (send-nums "dir" (append (list k (- k n-pts)) (ext-sat-dir (- k n-pts)))))
            ((= k (+ n-pts n-dirs)) (send-nums "info" (cons k info)))
            (t {
                    (var j (- k n-pts n-dirs 1))
                    (var tr (ext-sat-trace j))
                    (var rep (ext-sat-rep (- j (to-i (ix info 4)))))
                    (cond
                        (tr (send-nums "tr" (cons k tr)))
                        (rep (send-nums "rep" (cons k rep)))
                        (t (send-nums "end" (list k)))
                    )
            })
        )
})

; The resistance from the voltage at two DC currents, the same measurement as in the motor detection, which
; gives the voltage over the current. The dead time adds a voltage that does not grow with the current, so
; that this is above the resistance, the more so the lower the current. The slope between the two leaves it
; out. Sends (res slope i1 r1 i2 r2) and returns the slope, or -1 when a measurement failed.
(defun measure-res (i2) {
        (var i1 (* 0.5 i2))
        (var r1 (conf-measure-res i1 1000))
        (var r2 (if (and r1 (> r1 0)) (conf-measure-res i2 1000) -1))
        (if (and r2 (> r2 0))
            {
                (var r (/ (- (* r2 i2) (* r1 i1)) (- i2 i1)))
                (send-acked (nums-str "res" (list r i1 r1 i2 r2)))
                (if (> r 0) r -1)
            }
            -1
        )
})

; Aligns the rotor and runs current triangles at angles evenly from the q axis to the negative d axis,
; repeats times each. The current is at most current, and its d component at most current-d. With
; current-d at 0 only the q axis is measured. With meas-res above 0 the resistance is measured first, at up to
; half of the current, and used in place of the one in the configuration. order is 1 for the triangles positive
; first, -1 negative first and 0 alternating between the repeats. With locked at 1 the rotor is aligned once and
; held until (cont), so that it can be locked there for all repeats. conf-get has no dead time, so the UI
; sends it.
(defun run (current current-d angles ramp-ms align repeats meas-res order locked dead-time-us) {
        (var dirs (if (> current-d 0) angles 1))
        (var total (* repeats dirs))
        ; The resistance measurement sets the current without the motor current limit
        (var i-res (if (> align (* 0.5 current)) align (* 0.5 current)))
        (var i-lim (conf-get 'l-current-max))
        (var res (if (> meas-res 0) (measure-res (if (> i-res i-lim) i-lim i-res)) 0))
        (var ran nil)
        (cond
            ((< res 0) (send-acked (nums-str "err" (list -6))))
            ((ext-sat-start current current-d dirs ramp-ms align repeats dead-time-us res order locked) {
                (sleep 0.05)
                (var shown -2)
                (loopwhile (busy) {
                        ; -1 while the rotor is being locked, so that the run is shown again after it
                        (var s (ext-sat-state))
                        (var n (if (= (car s) 4) -1 (cdr s)))
                        (if (not (= n shown)) {
                                (send-acked (if (< n 0) "lock" (nums-str "run" (list n total))))
                                (setq shown n)
                        })
                        (sleep 0.1)
                })
                (var state (car (ext-sat-state)))
                (setq ran t)
                ; With the check that stopped it, see ext-sat-info
                (if (not (= state 3)) (send-acked (nums-str "err" (cons state (drop (ext-sat-info) 8)))))
            })
            (t (send-acked (nums-str "err" (list (car (ext-sat-state))))))
        )
        ; With results and their number the UI fetches them, see send-item
        (send-acked (if ran (nums-str "results" (list (n-items))) "done"))
})

(defun start (current current-d angles ramp-ms align repeats meas-res order locked dead-time-us)
    (spawn run current current-d angles ramp-ms align repeats meas-res order locked dead-time-us)
)

(defun stop () (ext-sat-stop))

(defun cont () (ext-sat-continue))

(defun event-handler ()
    (loopwhile t
        (recv
            ((event-data-rx . (? data)) (trap (eval (read data))))
            (_ nil)
)))

(event-register-handler (spawn event-handler))
(event-enable 'event-data-rx)
