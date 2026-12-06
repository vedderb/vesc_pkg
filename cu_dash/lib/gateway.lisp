; VESC Tool virtual CAN 253. Native firmware owns host callbacks; this worker
; owns one downstream request. Settings writes and motor commands are never retried.
@const-start
(defun gw-esp-send (dest b) { (var r (esp-send dest b)) (and (eq (car r) 'exit-ok) (eq (ix r 1) t)) })
(defun gw-context () (cond
        ((and (link-carries) link-saved (>= gw-link-target 0)) (list 1 link-mac gw-link-target))
        ((and cfg-vb-en vb-linked (not vb-stale) (< (secs-since vb-last) 2.0))
            (list 2 cfg-vb-mac vb-fwd))
        (t nil)))
; Keep a route snapshot while another worker may change the selected controller.
(defun gw-target () {
        (var ctx gw-route-context)
        (if (and ctx (= (ix ctx 0) 1)) (ix ctx 2) cfg-esc-id)
})
; A sender retains its buffer until the native write finishes, even after cancellation.
(defun gw-finish () (atomic {
            (if gw-job {
                    (if (not gw-probe) (gateway-cancel (ix gw-job 0)))
                    (if (not (eq gw-job gw-ble-sending)) (free (ix gw-job 1)))
            })
            (def gw-job nil) (def gw-ble-busy false)
}))
(defun gw-motor-identity (b) {
        (var n (buflen b)) (var i 3)
        (loopwhile (and (< i n) (!= (bufget-u8 b i) 0)) (setq i (+ i 1)))
        (and (< (+ i 15) n) (= (bufget-u8 b (+ i 15)) 0))
})
; Complete a reply and release ownership atomically before the next job can start.
(defun gw-receive (ticket target b) (atomic {
            (if (and gw-job (= ticket (ix gw-job 0)) (= target (gw-target))
                    (> (buflen b) 0) (= (bufget-u8 b 0) (bufget-u8 (ix gw-job 1) 0))
                    (eq gw-route-context (gw-context)) (< (secs-since gw-start) 3.0)) {
                    (if gw-probe {
                            (if (gw-motor-identity b) { (def gw-online true) (def gw-good-t (systime)) })
                        } {
                            (gateway-reply ticket b)
                            (def gw-good-t (systime))
                    })
                    (if (= (ix gw-route-context 0) 2)
                        { (def gw-ble-yield-frame vb-frames)
                            (if (> gw-ble-attempt 1) (def gw-ble-drain-t (systime))) })
                    (free (ix gw-job 1))
                    (def gw-job nil) (def gw-ble-busy false)
            })
}))
(defun gw-radio (src b) {
        (var ctx gw-route-context)
        (if (and gw-job link-saved (eq src link-mac) ctx (= (ix ctx 0) 1)) {
                (var r (gw-wire-feed b 2))
                (if r { (gw-receive (ix r 0) (ix r 1) (ix r 2)) (free (ix r 2)) })
        })
})
(defun gw-app-command (b) (member (bufget-u8 b 0) '(36 138)))
(defun gw-app-reply (b) {
        (var ctx gw-route-context)
        (if (and gw-app-supported ctx (= (ix ctx 0) 2)
                (member (bufget-u8 b 0) '(36 135))) (gateway-app-reply b))
})
; Only these fixed-shape telemetry reads may be retried. Never replay a write.
(defun gw-ble-read (p) {
        (var c (bufget-u8 p 0)) (var n (buflen p))
        (or (and (= n 1) (member c '(4 47)))
            (and (= n 3) (member c '(65 128)))
            (and (= n 5) (= c 51)))
})
; Selective reads must match their mask or index as well as the command byte.
(defun gw-ble-matches (p b) {
        (var c (bufget-u8 p 0))
        (and (= c (bufget-u8 b 0))
            (or (not (gw-ble-read p))
                (cond
                    ((= c 65) (and (>= (buflen b) 3) (= (bufget-u16 p 1) (bufget-u16 b 1))))
                    ((= c 51) (and (>= (buflen b) 5) (= (bufget-u32 p 1) (bufget-u32 b 1))))
                    ((= c 128) (and (>= (buflen b) 5) (= (bufget-u16 p 1) (bufget-u32 b 1))))
                    (t true))))
})
(defun gw-ble-reply (b) {
        (var ticket (atomic (if (and gw-ble-busy gw-job
                        (gw-ble-matches (ix gw-job 1) b)) (ix gw-job 0) nil)))
        (if ticket (gw-receive ticket (gw-target) b))
        (not (eq ticket nil))
})
(defun gw-send-job () {
        (def gw-start (systime))
        (gw-wire-reset)
        (if (= (ix gw-route-context 0) 1)
            (gw-wire-send gw-esp-send link-mac 1 (gw-target) (ix gw-job 0) (ix gw-job 1))
            { (def gw-ble-sent false) (def gw-ble-attempt 0) (def gw-ble-busy true) true })
})
; Share fresh dashboard data, drain late duplicates, and allow one telemetry retry.
(defun gw-ble-poll () {
        (var refresh (atomic (and gw-job gw-ble-busy (not gw-ble-sent)
                    (not vb-poll-pending) (= vb-len 0) (= vb-frames gw-ble-yield-frame)
                    (>= (secs-since vb-last) 0.5)
                    (!= (bufget-u8 (ix gw-job 1) 0) vb-cmd))))
        (if refresh { (vb-poll) (whl-keep) })
        (if (atomic (and gw-job gw-ble-busy (not gw-ble-sent) vb-poll-pending)) (vb-poll))
        (var job (atomic (if (and gw-job gw-ble-busy
                        (not gw-ble-sending) (not vb-poll-pending) (= vb-len 0)
                        (or
                            (and (not gw-ble-sent) (>= (secs-since gw-ble-drain-t) 0.15)
                                (or (!= vb-frames gw-ble-yield-frame) (< (secs-since vb-last) 0.5)
                                    (= (bufget-u8 (ix gw-job 1) 0) vb-cmd)))
                            (and gw-ble-sent (= gw-ble-attempt 1)
                                (gw-ble-read (ix gw-job 1)) (>= (secs-since gw-ble-send-t) 0.35)))) {
                        (if gw-ble-sent (def gw-ble-retries (+ gw-ble-retries 1)))
                        (def gw-ble-attempt (+ gw-ble-attempt 1))
                        (def gw-ble-send-t (systime))
                        (def gw-ble-sent true) (def gw-ble-sending gw-job) gw-job
                    } nil)))
        (if job {
                (if (= (bufget-u8 (ix job 1) 0) vb-cmd) (whl-keep))
                (var r (trap (vb-send (ix job 1))))
                (var ok (and (eq (car r) 'exit-ok) (eq (ix r 1) t)))
                (var drop-needed false)
                (atomic {
                        (if (eq gw-job job) {
                                (if (not ok) {
                                        (def gw-errors (+ gw-errors 1)) (def gw-error 'ble-send-failed)
                                        (def vb-stale true) (setq drop-needed true)
                                        (if (not gw-probe) (gateway-cancel (ix job 0)))
                                        (free (ix job 1)) (def gw-job nil) (def gw-ble-busy false)
                                        (def gw-online false)
                                    } (if (and gw-app-supported (gw-app-command (ix job 1))) {
                                            (gateway-done (ix job 0))
                                            (def gw-ble-yield-frame vb-frames)
                                            (free (ix job 1)) (def gw-job nil) (def gw-ble-busy false)
                                }))
                            } (free (ix job 1)))
                        (def gw-ble-sending nil)
                })
                (if drop-needed (vb-drop))
        })
})
(defun gw-tick () {
        (var ctx (gw-context))
        (if (not (eq ctx gw-route-context)) {
                (gw-finish) (gw-wire-reset)
                (def gw-online false) (def gw-route-context ctx)
                (def gw-route-key (+ gw-route-key 1u32))
                (def gw-probe-t 0)
        })
        (if (and gw-job (> (secs-since gw-start) 3.0)) {
                (if gw-ble-busy { (vb-drop) (def vb-stale true) })
                (gw-finish) (def gw-online false)
        })
        (gateway-route gw-route-key (if (and ctx gw-online (< (secs-since gw-good-t) 5.0)) 1 0)
            (if (and gw-app-supported ctx (= (ix ctx 0) 2)) 1 0))
        (if (and ctx (not gw-job)) {
                (def gw-probe false)
                (def gw-job (gateway-next))
                (if (and (not gw-job) (> (secs-since gw-probe-t) 2.0)
                        (or (not gw-online) (> (secs-since gw-good-t) 2.0))) {
                        (def gw-probe-t (systime)) (def gw-probe true)
                        (def gw-probe-seq (bitwise-and (+ gw-probe-seq 1u32) 0x7fffffffu32))
                        (def gw-job (list gw-probe-seq (bufcreate 1)))
                })
                (if gw-job (if (not (gw-send-job)) { (gw-finish) (def gw-online false) }))
        })
})
(defun gw-start-worker () {
        (if (eq (car (trap (gateway-route 0 0 0))) 'exit-ok) {
                (def gw-app-supported (eq (car (trap (gateway-done 0u32))) 'exit-ok))
                (def gw-probe-seq (to-u (rand (systime))))
                (def gw-running true)
                (loopwhile-thd ("Gateway" 300) t {
                        (var r (trap (gw-tick)))
                        (if (eq (car r) 'exit-error) {
                                (def gw-errors (+ gw-errors 1)) (def gw-error r)
                                (trap (gw-finish)) (trap (gateway-route 0 0 0))
                                (def gw-online false)
                        })
                        (sleep 0.01)
                })
        })
})
(defun gw-info () (print (list "gateway" gw-online "route" gw-route-context
            "busy" (not (eq gw-job nil)) "errors" gw-errors gw-error)))
@const-end
(def gw-route-context nil) (def gw-route-key 0u32)
(def gw-online false) (def gw-good-t 0) (def gw-start 0)
(def gw-job nil) (def gw-probe false) (def gw-probe-seq 0u32) (def gw-probe-t 0)
(def gw-ble-busy false) (def gw-ble-sent false)
(def gw-ble-sending nil)
(def gw-ble-attempt 0) (def gw-ble-send-t 0)
(def gw-ble-retries 0) (def gw-ble-drain-t 0)
(def gw-ble-yield-frame -1)
(def gw-app-supported false)
(def gw-running false) (def gw-errors 0) (def gw-error nil)
(def gw-link-target -1)
