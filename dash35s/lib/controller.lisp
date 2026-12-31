(def controller-id -1)
(def controller-pack-limits nil)

@const-start

(defun controller-dash-online ()
    (and (not standalone-active) (> dash-esc-last 0)
        (< (secs-since dash-esc-last) dash-esc-timeout)))

(defun controller-call (id operation code) {
    (var expression (list 'list '(can-local-id) (list 'quote operation) code))
    (if (<= (buflen (flatten (list (can-local-id) expression))) 500) {
        (var result (trap (rcode-run id 0.25 expression)))
        (var reply (if (eq (first result) 'exit-ok) (second result)))
        (if (and (list? reply) (number? (first reply)) (= (first reply) id)
            (eq (second reply) operation))
            (ix reply 2))
    })
})

(defun controller-read-limits (id) {
    ; Runs on the ESC, where only the firmware functions are sure to exist. Has to fit in one request,
    ; see controller-call.
    (var limits (controller-call id 'dash35s-pack
        '(atomic
            (var total (fn (name) {
                (var sum (conf-get name))
                (select-motor 2)
                (if (= (get-selected-motor) 2) (setq sum (+ sum (conf-get name))))
                (select-motor 1)
                sum
            }))
            (list (total 'l-in-current-max) (total 'l-in-current-min)))))
    (if (and (list? limits) (= (length limits) 2)
        (number? (first limits)) (number? (second limits))
        (>= (first limits) 0) (<= (second limits) 0))
        (list (first limits) (- (second limits)) (systime)))
})

(defun controller-current-limits ()
    (if (and controller-pack-limits (< (secs-since (ix controller-pack-limits 2)) 12.0))
        controller-pack-limits))

(defun controller-discover (id) {
    (var limits (if (and (!= id (can-local-id)) (can-ping id))
        (controller-read-limits id)))
    (if limits {
        (setq controller-pack-limits limits)
        id
    } -1)
})

(defun controller-thread () {
    (var source nil)
    (var scan-id 0)
    (var scan-at nil)
    (var limits-at nil)
    (loopwhile t {
        (var dash-online (controller-dash-online))
        (var source-now (list dash-online settings-esc-id standalone-esc-id))
        (if (not-eq source source-now) {
            (setq source source-now)
            (setq controller-id (cond
                ((and dash-online (> settings-esc-id 0)) settings-esc-id)
                (standalone-active standalone-esc-id)
                (t -1)))
            (setq controller-pack-limits nil)
            (setq scan-id 0)
            (setq scan-at nil)
            (setq limits-at nil)
        })

        (if (and dash-online
            (< controller-id 0)
            (or (not scan-at) (> (secs-since scan-at) 10.0))) {
            (var candidate (if (= scan-id 0) (standalone-pick-esc) -1))
            (setq controller-id (controller-discover (if (>= candidate 0) candidate scan-id)))
            (if (and (= scan-id 0) (> candidate 0) (< controller-id 0))
                (setq controller-id (controller-discover 0)))
            (if (>= controller-id 0) (setq limits-at (systime)))
            (setq scan-id (mod (+ scan-id 1) 254))
            (if (= scan-id 0) (setq scan-at (systime)))
        })

        (var id controller-id)
        (if (and (>= id 0)
            (or dash-online (esc-recent id))
            (or (not limits-at) (> (secs-since limits-at) 5.0))) {
            (setq limits-at (systime))
            (var limits (controller-read-limits id))
            (cond
                (limits (setq controller-pack-limits limits))
                ((and dash-online (= settings-esc-id 0)) {
                    (setq controller-id -1)
                    (setq controller-pack-limits nil)
                    (setq limits-at nil)
                }))
        })
        (sleep 0.08)
    })
})

@const-end
