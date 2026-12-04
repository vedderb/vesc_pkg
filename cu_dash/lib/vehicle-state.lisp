;! Vehicle values.
; Carved out of main.lisp. This file is one contiguous run of that
; program and is read back in its original position, so the order of
; evaluation is exactly what it was.
;
; pack and battery state, and the build stamp

@const-start
; pack state, filled in by the bms frame from the link
(def bms-n 0)          (def bms-cells nil)
(def bms-i 0.0)        (def bms-ah 0.0)     (def bms-ahfull 0.0)
(def bms-tmax 0.0)     (def bms-tmin 0.0)
(def bms-charging false)
(def bms-v 0.0)        (def bms-soc 0.0)
(def bms-last 0)
(def e2-last nil)
(defun e2-live () (and e2-last (< (secs-since e2-last) 2.0)))

; ANT BMS on the second BLE link. Off until a battery is chosen, because a
; display with no pack attached should not spend its radio looking for one.
(def cfg-ab-en false)
(def cfg-ab-mac "")
(def cfg-ab-period 5.0)   ; seconds between requests; a pack is not urgent

; Regen is also current into the battery, so charging current alone must not
; replace the riding page. Every speed reading from the controller (Bluetooth
; or a link board) that shows movement hides the charging page, and it stays
; hidden until 20 s have passed without one. With no controller on at all, as
; on many chargers, nothing has moved and the page shows straight away.
(def ride-t nil)
(defun charge-speed-sample ()
    (if (>= (abs d-speed) 0.5) (def ride-t (systime))))
(defun charge-parked () (or (not ride-t) (>= (secs-since ride-t) 20.0)))
(def bl-night-on false)
(def btn-debug false)
(def touch-ok false)   ; the driver loads in its own thread
; printed at boot so the running build is never in doubt
; The package version (the version file). A board in the field prints this
; at boot and answers it over the REPL.
(def build-id (str-merge "v" cu-package-version))
(def layout-ver 13)   ; bumped when auto placement changes


@const-end
