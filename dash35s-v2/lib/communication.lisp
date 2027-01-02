(def log-active false)
(def demo-active nil)
(def rx-cnt-can 0)
(def cruise-new-msg-rx false)
(def can-pack-limits nil)

(def rx-stamps (map (fn (x) nil) (range 17)))

@const-start

(def can-dlc '((20 . 8) (21 . 8) (22 . 8) (23 . 8) (24 . 8) (25 . 4)
    (30 . 6) (31 . 3) (35 . 7) (36 . 5) (202 . 1) (203 . 2) (204 . 6) (207 . 4)))
(def rx-invalid 0)
(def rx-cruise-at nil)
(def rx-ambient-at nil)
(def rx-clock-at nil)

(defun recent (ts limit) (and ts (< (secs-since ts) limit)))

(defun esc-recent (id) {
    (var age (can-msg-age id 1))
    (and age (< age 2.0))
})
(defun sid-live (id) (recent (ix rx-stamps (- id 20)) 1.0))
(defun esc-live () (recent stats-speed-at 0.6))
(defun speed-live () (or (number? gps-kmh) (esc-live)))
(defun speed-kmh () (if gps-kmh gps-kmh stats-kmh))
; Without dash_esc and GPS stats-kmh is in kERPM, as the motor poles, the gearing and the wheel are not known here
(defun speed-erpm () (and standalone-active (not gps-kmh)))
(defun speed-shown () (if (speed-erpm) stats-kmh (u-speed (speed-kmh))))
(defun speed-unit () (if (speed-erpm) "kERPM" (u-speed-str)))
(defun voltage-live () (if standalone-active (esc-live) (sid-live 24)))
(defun soc-live ()
    (or battery-a-connected
        (if standalone-active
            (and (> (get-bms-val 'bms-cell-num) 0) (< (get-bms-val 'bms-msg-age) 5.0))
            (esc-live))))

(defun temps-live () (if standalone-active (esc-live) (sid-live 21)))
(defun battery-temp-live ()
    (if standalone-active (and (esc-live) (recent stats-batt-temp-at 0.6)) (sid-live 21)))

(defun trip-live () (and (not standalone-active) (sid-live 22)))
(defun cruise-live ()
    (and cruise-control-active (sid-live 24)
        (or (recent rx-cruise-at 1.0) (sid-live 30))))

(defun gnss-position (max-age)
    (if settings-gnss {
        (var age (gnss-age))
        (if (and (number? age) (>= age 0.0) (< age max-age)) {
            (var pos (gnss-lat-lon))
            (var lat (first pos))
            (var lon (second pos))
            (if (and (number? lat) (number? lon) (<= (abs lat) 90.0) (<= (abs lon) 180.0)
                (or (!= lat 0.0) (!= lon 0.0))) pos)
        })
    }))

; The distance in meters and the direction in degrees
(defun travel (from to) {
    (var north (* 111320.0 (- (first to) (first from))))
    (var east (* 111320.0 (cos (* (first to) 0.017453293)) (- (second to) (second from))))
    (list (sqrt (+ (* north north) (* east east))) (* (atan2 east north) 57.29578))
})

(defun gps-speed ()
    (if (gnss-position config-gps-max-age) {
        (var hdop (gnss-hdop))
        (var speed (gnss-speed))
        (if (and (number? hdop) (> hdop 0.0) (<= hdop config-gps-max-hdop)
            (number? speed) (>= speed 0.0) (not (is-inf speed)))
            (* speed 3.6))
    }))

(defun expire-sources () {
    (if (not (recent (ix rx-stamps 15) 5.0)) {
        (setq battery-a-connected nil)
        (setq battery-a-charging nil) ; Keeps the display in neutral
    })
    (if (not (recent (ix rx-stamps 16) 5.0)) (setq battery-b-connected nil))
    (if (not (recent rx-cruise-at 1.0)) (setq cruise-new-msg-rx nil))
    (if (not (recent rx-ambient-at 10.0)) (setq temp-ambient-rx nil))
    (if (not (recent rx-clock-at 65.0)) (setq date-time nil))
})

(defun proc-sid (raw-id data) {
    (var id (to-i raw-id))
    (var min-len (assoc can-dlc id))
    (var size (buflen data))
    (if min-len
        (if (or (< size min-len) (> size 8) (and (= id 207) (!= size 4)))
            (setq rx-invalid (+ rx-invalid 1))
            (comm-decode id data)))
    (free data)
})

(defun comm-decode (id data) {
    (cond
        ((= id 20) {
            (if (not battery-a-connected)
                (def stats-battery-soc (/ (bufget-i16 data 0) 1000.0)))
            (def stats-duty (/ (bufget-i16 data 2) 1000.0))

            (if (not standalone-active) (def stats-kmh (/ (bufget-i16 data 4) 10.0)))
            (def stats-kw (/ (bufget-i16 data 6) 100.0))
            (setq stats-speed-at (systime))
            (def stats-updated true)
        })
        ((= id 21) {
            (def stats-temp-battery (/ (bufget-i16 data 0) 10.0))
            (def stats-temp-esc (/ (bufget-i16 data 2) 10.0))
            (def stats-temp-motor (/ (bufget-i16 data 4) 10.0))
            (def stats-angle-pitch (/ (bufget-i16 data 6) 100.0))
        })
        ((= id 22) {
            (def stats-wh (/ (bufget-u16 data 0) 10.0))
            (def stats-wh-chg (/ (bufget-u16 data 2) 10.0))
            (def stats-km (/ (bufget-u16 data 4) 10.0))
            (def stats-fault-code (bufget-u16 data 6))
        })
        ((= id 23) {
            (def stats-amps-avg (bufget-u16 data 0))
            (def stats-amps-max (bufget-u16 data 2))
            (def stats-amps-now (bufget-i16 data 4))
            (if (not battery-a-connected) (def stats-battery-ah (bufget-u16 data 6)))
        })
        ((= id 24) {
            (def stats-vin (/ (bufget-u16 data 0) 10.0))
            (def stats-odom (/ (bufget-u32 data 2) 10.0))
            (def cruise-control-speed (/ (bufget-u16 data 6) 10.0))
        })
        ((= id 30) {
            (var indicate-l (= (bufget-u8 data 0) 1))
            (var indicate-r (= (bufget-u8 data 1) 1))
            (def indicate-ms (bufget-u16 data 2))
            (def highbeam-on (= (bufget-u8 data 4) 1))

            (if (not cruise-new-msg-rx)
                (setq cruise-control-active (eq (bufget-u8 data 5) 1)))

            (if (or (and indicate-l (not indicate-l-on)) (and indicate-r (not indicate-r-on)))
                (def indicator-timestamp (systime)))

            (def indicate-l-on indicate-l)
            (def indicate-r-on indicate-r)
        })
        ((= id 31) {
            (def kickstand-down (= (bufget-u8 data 0) 0))
            (def performance-mode (match (bufget-u8 data 2)
                (0 'eco)
                (1 'normal)
                (2 'sport)
                (_ {
                    (print "Error: Invalid performance mode")
                    'eco
                })))
        })
        ((= id 35) {
            (def stats-battery-soc (/ (bufget-i16 data 0) 1000.0))
            (def battery-a-charging (eq (bufget-u8 data 2) 1))
            (def battery-a-chg-time (bufget-u16 data 3))
            (def stats-battery-ah (/ (bufget-u16 data 5) 10.0))
            (def battery-a-connected true)
        })
        ((= id 36) {
            (def battery-b-soc (/ (bufget-i16 data 0) 1000.0))
            (def battery-b-charging (eq (bufget-u8 data 2) 1))
            (def battery-b-chg-time (bufget-u16 data 3))
            (def battery-b-connected true)
        })
        ((= id 25) {
            (var log-new (= (bufget-u8 data 0) 1))
            (if (not-eq log-new log-active)
                (notify (if log-new '(0x006642 "ESC log" "Started") '(0x174A87 "ESC log" "Stopped"))))
            (setq log-active log-new)

            (var mode-new (bufget-u8 data 1))
            (if (and (> (secs-since mode-cmd-ts) 2.0) (< mode-new drive-mode-num))
                (setq drive-mode mode-new))

            (setq service-mode (= (bufget-u8 data 2) 1))
            (setq motor-bad (= (bufget-u8 data 3) 1))
        })
        ((= id 202) {
            (setq cruise-control-active (= (bufget-u8 data 0) 1))
            (setq rx-cruise-at (systime))
            (setq cruise-new-msg-rx true)
        })
        ((= id 203) {
            (setq temp-ambient (/ (bufget-i16 data 0) 10.0))
            (setq rx-ambient-at (systime))
            (setq temp-ambient-rx true)
        })
        ((= id 204) {
            (setq date-time (map (fn (x) (bufget-u8 data x)) (range (buflen data))))
            (setq rx-clock-at (systime))
            (setq date-time-rx true)
        })
        ((and (= id 207) (= (buflen data) 4))
            (setq can-pack-limits (list
                (/ (bufget-u16 data 0) 10.0)
                (/ (bufget-u16 data 2) 10.0)
                (systime)))))

    (if (<= id 36) (setix rx-stamps (- id 20) (systime)))
    (if (or (and (>= id 20) (<= id 24)) (= id 30) (= id 31))
        (setq dash-esc-last (systime)))
    (setq rx-cnt-can (+ rx-cnt-can 1))
})

(defun event-handler ()
    (loopwhile t
        (recv
            ; From the package page
            ((event-data-rx . (? data)) (trap (eval (read data))))
            ((event-esp-now-rx (? src) _ (? data) _) { (trap (nearby-rx src data)) (free data) })
            ((event-can-sid . ((? id) . (? data))) (trap (proc-sid id data)))
            (_ nil))))

(defun comm-tx-thread () {
    (var buf (bufcreate dm-io 8))
    (sleep 1.0)

    (loopwhile t {
        (can-send-sid 201 (list drive-mode (if light-on 1 0) 0 0 0 0 0 0))

        (bufclear buf)
        (bufset-i8 buf 0 (read-setting 'whl-active))
        (bufset-i16 buf 2 (* (read-setting 'whl-start) 10.0))
        (bufset-i16 buf 4 (* (read-setting 'whl-end) 10.0))
        (bufset-i16 buf 6 (* (read-setting 'whl-kd) 10000.0))
        (can-send-sid 202 buf)

        (sleep 0.1)
    })
})

(defun comm-send-event (event-id) {
    (var buf (bufcreate dm-io 2))
    (bufset-u8 buf 0 event-id)
    (can-send-sid 250 buf)
})
