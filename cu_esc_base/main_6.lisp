; Firmware 6.00 adapter: same controller-owned mode table and wire protocol.
; The native helper holds the larger profile logic outside the old Lisp heap.
; 6.00 cannot call exit-error, so the call stops the program with an error;
; the print says why.
(if (not (load-native-lib cu-power-six-native)) (progn
    (print "cu_esc_base: power helper did not load; package stopped")
    (exit-error 'power-helper)))
; Keep in step with the version file (6.00 does not load version.lisp here).
(def base-version "1.3-fw6")
(def build-id "esc-1.3-fw6")
; Existing iOS clients probe symbols with (trap ...). 6.00 provides
; spawn-trap instead; keep each probe's result in a private child context.
(defun pm-probe (work)
    (progn (spawn-trap 150 work)
        (recv ((exit-ok (? child) (? value)) (list 'exit-ok value))
              ((exit-error (? child) (? reason)) (list 'exit-error reason)))))
(define trap (macro (expression) (list 'pm-probe (list 'lambda nil expression))))
(defun base-modes-status () (print (cons "base-modes" (ext-pm-table))))
(defun base-status () (print (cons "base" (cons base-version (ext-pm-status)))))
(defun save-modes-checked (expected requested)
    (let ((result (ext-pm-save expected requested)))
        (send-data (cond ((= result 0) "msg Modes saved")
                         ((= result 16) "msg Modes changed elsewhere; reload before saving")
                         ((= result 32) "msg Stop and select Neutral before saving modes")
                         (t "msg Invalid modes or storage failure; reload before saving")))))
(defun send-modes () (send-data (str-merge "modes " (foldl (fn (text v) (str-merge text (str-from-n v "%.6f "))) "" (ext-pm-table)))))
; 6.00 has no rest-args, so the 13 mode values are named parameters.
(defun save-modes (a b c d e f g h i j k l m)
    (save-modes-checked (ext-pm-table) (list a b c d e f g h i j k l m)))
(defun send-status () (send-data (str-merge "status " (str-from-n (ext-pm-mode) "%d") " 0 -1")))
(defun pm-snapshot () (list (conf-get 'l-current-min-scale) (conf-get 'l-current-max-scale)
    (conf-get 'min-speed) (conf-get 'max-speed) (conf-get 'l-min-duty) (conf-get 'l-max-duty)
    (conf-get 'l-watt-min) (conf-get 'l-watt-max)))
(def pm-keys '(l-current-min-scale l-current-max-scale min-speed max-speed l-min-duty l-max-duty l-watt-min l-watt-max))
(defun pm-apply (keys values) (if values (progn
    (conf-set (car keys) (car values)) (pm-apply (cdr keys) (cdr values)))))
(defun pm-data (data) (if (not (ext-pm-rx -1 data))
    (pm-probe (fn () (eval (read (ext-pm-text data)))))))
(defun pm-events () (loopwhile t (recv
    ((event-data-rx . (? data)) (pm-data data))
    ((event-can-sid . ((? id) . (? data))) (ext-pm-rx id data))
    (_ nil))))
(def base-ready (apply ext-pm-start (append (pm-snapshot) (list (conf-get 'controller-id)))))
(conf-set 'l-current-max-scale 0.0)
(event-register-handler (spawn 150 pm-events))
(event-enable 'event-can-sid)
(event-enable 'event-data-rx)
; Keep the physical ADC throttle/brake attached. Firmware 6's detach API does
; not have firmware 7's independent ADC2 selection.
(app-adc-detach 2 1)
(spawn 150 (fn () (loopwhile t (progn
    (if (not base-ready) (conf-set 'l-current-max-scale 0.0))
    (pm-apply pm-keys (apply ext-pm-tick (pm-snapshot)))
    (app-adc-override 2 (if (= (ext-pm-mode) 0) 1 0))
    (set-aux 1 (ext-pm-light))
    (set-aux 2 (ext-pm-light))
    (sleep 0.1)))))
