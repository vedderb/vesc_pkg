(def v0 0.0)
(def v1 0.0)
(def usb 0)

@const-start

(def input-double-timeout 0.18)
(def input-hold-time 0.85)

(defun input-button-step (index)
    (if (= index 1) 1 -1))

; M, +, - and on/off
(defun input-decode-buttons (a b)
    (list
        (and (>= b 0.2) (< b 0.54))
        (and (>= b 0.93) (< b 1.6))
        (and (>= b 0.54) (< b 0.93))
        (< a 0.3)))

; The action of a double click, nil when the button has none here
(defun input-double-action (view index)
    (cond
        ((= page-now page-num) (if (and (= index 0) (not-eq settings-reset-state 'confirm)) 'previous-tab))
        ((or (btn-page-action view index)
            (and (eq view page-history) (or history-confirm (= index 1) (= index 2)))) nil)
        ((!= (ix btn-actions-double index) 0) (ix btn-actions-double index))
        ((= (ix btn-actions-short index) 1) 2)))

(defun input-click (index elapsed pending) {
    (var previous (ix pending index))
    (var page-before (ix previous 2))
    (var view (ix pages page-now))
    (var same-view (and previous (eq (first previous) view)))
    (var again (and same-view (< (secs-since (second previous)) (+ input-double-timeout elapsed))))
    (var action (input-double-action view index))
    (var short (ix btn-actions-short index))
    (setix pending index nil)

    ; Waiting for a second click feels slow, so clicks that change the page or the tab
    ; act at once, and are undone if there is a second click
    (cond
        ((and again page-before)
            (if (= page-now page-num) (settings-step-tab -2) {
                (setq page-now page-before)
                (btn-do-action (input-double-action (ix pages page-now) index))
            }))
        (again (btn-do-action action))
        (t {
            (if (and same-view (not page-before)) (btn-short index))
            (var page page-now)
            (var at-once (or (not action) (eq action 'previous-tab) (= short 1) (= short 2)))
            (if at-once (btn-short index))
            (if action (setix pending index (list (ix pages page-now) (systime) (if at-once page))))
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
            (sleep 0.015)
            (setq sample (trap (btn-read)))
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
                        (if (and prev (not (ix prev 2)) (eq (first prev) (ix pages page-now))) (btn-short i))
                        (btn-long i)
                    })
                    ((and prev (eq prev (ix pending i)) (not raw) (not (ix stable i))
                        (>= (secs-since (second prev)) input-double-timeout)) {
                        (setix pending i nil)
                        (if (and (not (ix prev 2)) (eq (first prev) (ix pages page-now))) (btn-short i))
                    }))
            })
        })
    })
})

@const-end
