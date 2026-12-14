(def v0 0.0)
(def v1 0.0)
(def usb 0)

@const-start

(def input-double-timeout 0.28)
(def input-hold-time 0.85)

(defun input-button-step (index)
    (if (= index 1) 1 -1))

(defun input-decode-buttons (a b) {
    (var plus (and (>= b 0.57) (< b 1.0)))
    (var minus (and (>= b 1.0) (< b 1.6)))
    (var buttons (list
        (and (>= b 0.2) (< b 0.57))
        (if settings-swap-plus-minus minus plus)
        (if settings-swap-plus-minus plus minus)
        (< a 0.3)))
    (if settings-reverse-buttons (reverse buttons) buttons)
})

(defun input-click (index elapsed pending) {
    (var previous (ix pending index))
    (var view (ix pages page-now))
    (var same-view (and previous (eq (car previous) view)))
    (var page-action (btn-page-double view index))
    (var tab (and (= page-now page-num) (= index 0) (not-eq settings-reset-state 'confirm)))
    (var action (ix btn-actions-double index))
    (if (and (= action 0) (= (ix btn-actions-short index) 1)) (setq action 2))

    (cond
        ((and (not tab) (or
            (= page-now page-num)
            (and (eq view page-history) (or history-confirm (= index 1) (= index 2)))
            (and (not page-action) (= action 0)))) {
            (setix pending index nil)
            (btn-short index)
        })
        ((and same-view (< (secs-since (cdr previous)) (+ input-double-timeout elapsed))) {
            (setix pending index nil)
            (cond
                (tab (settings-step-tab -1))
                ((eq page-action 'map-zoom) (map-change-zoom (input-button-step index)))
                ((eq page-action 'bms-group) (bms-step-group (input-button-step index)))
                (t (btn-do-action action)))
        })
        (t {
            (if same-view (btn-short index))
            (setix pending index (cons view (systime)))
        }))
})

(defun input-thread () {
    (var stable (list nil nil nil nil))
    (var candidate (list nil nil nil nil))
    (var pressed-at (list 0 0 0 0))
    (var held (list nil nil nil nil))
    (var pending (list nil nil nil nil))

    (loopwhile t {
        (var sample nil)
        (if (connected-usb) {
            (setq usb 1)
            (btn-pull-en nil)
            (looprange i 0 4 {
                (setix stable i nil)
                (setix candidate i nil)
                (setix pending i nil)
            })
            (sleep 0.08)
        } {
            (setq usb 0)
            (btn-pull-en t)
            (sleep 0.03)
            (setq sample (trap (btn-read)))
            (btn-pull-en nil)
        })

        (if (and sample (eq (first sample) 'exit-ok)) {
            (var (a b) (second sample))
            (setq v0 a)
            (setq v1 b)
            (var buttons (input-decode-buttons a b))
            (looprange i 0 4 {
                (var raw (ix buttons i))
                (var down (ix stable i))
                (var prev (ix pending i))
                (if (and (eq raw (ix candidate i)) (not-eq raw down)) {
                    (setix stable i raw)
                    (cond
                        (raw {
                            (setix pressed-at i (systime))
                            (setix held i nil)
                        })
                        ((not (ix held i)) (input-click i (secs-since (ix pressed-at i)) pending)))
                })
                (setix candidate i raw)

                (cond
                    ((and raw (ix stable i) (not (ix held i))
                        (>= (secs-since (ix pressed-at i)) input-hold-time)) {
                        (setix held i true)
                        (setix pending i nil)
                        (if (and prev (eq (car prev) (ix pages page-now))) (btn-short i))
                        (btn-long i)
                    })
                    ((and prev (eq prev (ix pending i)) (not raw) (not (ix stable i))
                        (>= (secs-since (cdr prev)) input-double-timeout)) {
                        (setix pending i nil)
                        (if (eq (car prev) (ix pages page-now)) (btn-short i))
                    }))
            })
        })
    })
})

@const-end
