(def rec-free nil)
(def rec-ready nil)
(def rec-history nil)
(def rec-selected 0)
(def rec-show-saved nil)
(def rec-running nil)
(def rec-command nil)
(def rec-delete-request nil)
(def rec-hold nil)
(def rec-error nil)
(def rec-started nil)
(def rec-last-motion nil)
(def rec-last-at nil)
(def rec-file nil)
(def rec-sequence 0)
(def rec-rate 1)
(def rec-origin nil)
(def rec-peak 0.0)
(def rec-last-check nil)
(def rec-preview nil)
(def rec-escs nil)
(def rec-bms nil)

@const-start

(def rec-fields '(
    ("dash35s_id" "Trip ID" "" 0)
    ("elapsed" "Duration" "s" 3)
    ("trip_vesc_abs" "Distance" "m" 2)
    ("cnt_wh" "Energy used" "Wh" 3)
    ("cnt_wh_chg" "Energy recovered" "Wh" 3)
    ("moving" "Moving time" "s" 1)
    ("peak" "Top speed" "km/h" 1)
    ("complete" "Complete" "" 0)
    ("cnt_ah" "Amp hours" "Ah" 4)
    ("cnt_ah_chg" "Recovered amp hours" "Ah" 4)
    ("mode" "Drive mode" "" 0)
    ("light" "Light" "" 0)
    ("charging" "Charging" "" 0)
    ("standalone" "CAN status" "" 0)
    ("fault" "Fault" "" 0)
    ("kmh_vesc" "Speed" "km/h" 1)
    ("power" "Power" "kW" 2)
    ("vin" "Voltage" "V" 1)
    ("soc" "Battery" "%" 1)
    ("temp_fet" "ESC temperature" "degC" 1)
    ("temp_motor" "Motor temperature" "degC" 1)
    ("trip_vesc" "Trip VESC" "m" 2)
    ("pitch" "Pitch" "rad" 2)
    ("gnss_lat" "Latitude" "deg" 7)
    ("gnss_lon" "Longitude" "deg" 7)
    ("gnss_alt" "Altitude" "m" 2)
    ("gnss_h_acc" "H. Accuracy GNSS" "m" 2)
    ("gnss_h_vel" "H. Speed GNSS" "km/h" 2)
    ("t_day_pos" "Time GNSS" "s" 3)
    ("Current" "Motor current" "A" 1)
    ("Current In" "Battery current" "A" 2)
    ("Duty" "Duty" "" 3)
))

; These have the same keys as in Log UI
(def rec-esc-fields '(
    ("V%d Current" "A")
    ("V%d Current In" "A")
    ("V%d Duty" "")
    ("V%d RPM" "")
    ("V%d Temp Fet" "degC")
    ("V%d Temp Motor" "degC")
    ("V%d ADC1" "V")
    ("V%d ADC2" "V")
    ("V%d Input Voltage" "V")
))

(defun rec-esc-values (id)
    (list (canget-current id) (canget-current-in id) (canget-duty id) (canget-rpm id)
        (canget-temp-fet id) (canget-temp-motor id) (canget-adc id 0) (canget-adc id 1) (canget-vin id)))

(defun rec-bms-fields () (append
    '(("bms_v_tot" "BMS Voltage" "V" 2) ("bms_i_in_ic" "BMS Current" "A" 2) ("bms_soc" "BMS SOC" "%" 2)
        ("bms_hum" "BMS Hum" "%" 2) ("bms_temp_hum" "BMS Temp Hum" "degC" 2))
    (map (fn (i) { (var key (str-from-n (+ i 1) "BMS_C%d")) (list key key "V" 3) }) (range (first rec-bms)))
    (map (fn (i) { (var key (str-from-n (+ i 1) "BMS_T%d")) (list key key "degC" 3) }) (range (second rec-bms)))))

(defun rec-bms-values () (append
    (list (get-bms-val 'bms-v-tot) (get-bms-val 'bms-i-in-ic) (* (get-bms-val 'bms-soc) 100.0)
        (get-bms-val 'bms-hum) (get-bms-val 'bms-temp-hum))
    (map (fn (i) (get-bms-val 'bms-v-cell i)) (range (first rec-bms)))
    (map (fn (i) (get-bms-val 'bms-temps-adc i)) (range (second rec-bms)))))

(defun rec-bms-live () (< (get-bms-val 'bms-msg-age) 5.0))

; Faster than the log, so that nearly every row gets new values
(defun rec-interval ()
    (if rec-running (clamp (/ 0.6 rec-rate) 0.0 0.1) 0.1))

(defun rec-close () {
    (var file rec-file)
    (setq rec-file nil)
    (if file (f-close file))
})

(defun rec-refresh-space () {
    (var info (f-fatinfo))
    (setq rec-free (if (and (number? (first info)) (> (second info) 0)) (first info)))
    (setq rec-last-check (systime))
})

(defun rec-read-row () {
    (var line (f-readline rec-file 1536))
    (if (and line (> (str-len line) 0) (= (bufget-u8 line (- (str-len line) 1)) 10)) {
        (var row (str-split line ";"))
        ; What trips from version 0.1 have
        (if (and (>= (length row) 29)
            (> (str-len (first row)) 0) (> (str-len (ix row 7)) 0)) row)
    })
})

(defun rec-read-trip (path) {
    (var size (f-size path))
    (var result nil)
    (if (and size (> size 0) (setq rec-file (f-open path "rb"))) {
        (var header (f-readline rec-file 6144))
        (var start (f-tell rec-file))
        (if (and header (= (str-find header "dash35s_id:Trip ID::0:0:0;") 0)
            (>= (str-find header ";t_day:Time:s:3:0:1") 0)) {
            (if (and (> size (+ start 3072)) (f-seek rec-file (- size 3072)))
                (f-readline rec-file 1536))
            (var last nil)
            (loopwhile (< (f-tell rec-file) size) {
                (var pos (f-tell rec-file))
                (var row (rec-read-row))
                (if row (setq last row))
                (if (<= (f-tell rec-file) pos) (setq size pos))
            })
            (if last {
                (var id (str-to-i (first last)))
                (var summary (list id (str-to-f (second last)) (/ (str-to-f (ix last 2)) 1000.0)
                    (str-to-f (ix last 3)) (str-to-f (ix last 4)) (str-to-f (ix last 5))
                    (str-to-f (ix last 6)) start (str-to-i (ix last 7))))
                (setq result (list id path summary size))
            })
        })
        (rec-close)
    })
    result
})

(defun rec-scan () {
    (setq rec-ready nil)
    (rec-refresh-space)
    (var found nil)
    (var offset 0)
    (var more rec-free)
    (loopwhile more {
        (var entries (f-ls "log_can" 16 offset))
        (setq offset (+ offset 16))
        (setq more (= (length entries) 16))
        (loopforeach entry entries {
            (var name (first entry))
            (var lower (str-to-lower name))
            (if (and (not (second entry)) (= (str-find lower "log_") 0)
                (> (str-len lower) 8) (eq (str-part lower (- (str-len lower) 4)) ".csv")) {
                (var item (rec-read-trip (str-merge "log_can/" name)))
                (if item {
                    (if (> (first item) rec-sequence) (setq rec-sequence (first item)))
                    (setq found (cons item found))
                })
            })
        })
        (setq found (take (sort (fn (a b) (> (first a) (first b))) found) 33))
    })
    (setq rec-history found)
    (setq rec-selected 0)
    (setq rec-ready (if rec-free true nil))
})

(defun rec-send (final) {
    (var speed (if (and (speed-live) (not (speed-erpm))) (speed-kmh)))
    (if (and speed (> speed rec-peak)) (setq rec-peak speed))
    (log-send-f32 -2 0 rec-sequence (secs-since rec-started)
        (* 1000.0 (- (second stats-moving) (first rec-origin)))
        (- stats-wh-local (second rec-origin)) (- stats-regen-local (ix rec-origin 2))
        (- (first stats-moving) (ix rec-origin 3)) rec-peak (if final 1 0)
        (- stats-ah-local (ix rec-origin 4)) (- stats-ah-regen (ix rec-origin 5))
        drive-mode (if light-on 1 0) (if (and battery-a-connected battery-a-charging) 1 0)
        (if standalone-active 1 0) (if (trip-live) stats-fault-code 0))
    (if speed (log-send-f32 -2 15 speed))
    (if (esc-live) (log-send-f32 -2 16 stats-kw))
    (if (voltage-live) (log-send-f32 -2 17 stats-vin))
    (if (soc-live) (log-send-f32 -2 18 (* stats-battery-soc 100.0)))
    (if (temps-live) (log-send-f32 -2 19 stats-temp-esc stats-temp-motor))
    (if (trip-live) (log-send-f32 -2 21 (* stats-km 1000.0)))
    (if (sid-live 21) (log-send-f32 -2 22 stats-angle-pitch))
    (if (and (not standalone-active) (sid-live 23)) (log-send-f32 -2 29 stats-amps-now))
    (if stats-pack-current (log-send-f32 -2 30 stats-pack-current))
    (if (esc-live) (log-send-f32 -2 31 stats-duty))

    (var i (length rec-fields))
    (loopforeach id rec-escs {
        (if (esc-recent id) (log-send-f32 -2 i (rec-esc-values id)))
        (setq i (+ i (length rec-esc-fields)))
    })
    (if (and rec-bms (rec-bms-live)) (log-send-f32 -2 i (rec-bms-values)))

    (var fix (map-fix))
    (if fix {
        (log-send-f64 -2 23 (first fix) (second fix))
        (log-send-f32 -2 25 (gnss-height) (* (gnss-hdop) 4.0) (* (gnss-speed) 3.6))
        (var date (gnss-date-time))
        (if (and (= (length date) 7) (>= (first date) 2020))
            (log-send-f64 -2 28 (+ (* (ix date 3) 3600) (* (ix date 4) 60)
                (ix date 5) (* (ix date 6) 0.001f64))))
    })
    (setq rec-last-at (systime))
})

(defun rec-begin () {
    (rec-scan)
    (if (or (not rec-free) (< rec-free 16)) (exit-error 'low-space))
    ; The log can have 120 fields
    (setq rec-escs (take (filter esc-recent (can-list-devs)) 4))
    (setq rec-bms (if (rec-bms-live)
        (list (clamp (get-bms-val 'bms-cell-num) 0 32) (clamp (get-bms-val 'bms-temp-adc-num) 0 10))))
    (var fields (append rec-fields
        (foldl append nil (map (fn (id) (map (fn (field) {
            (var key (str-from-n id (first field)))
            (list key key (second field) 2)
        }) rec-esc-fields)) rec-escs))
        (if rec-bms (rec-bms-fields))))
    (var i 0)
    (loopforeach field fields {
        (var (key name unit precision) field)
        (log-config-field -2 i key name unit precision (eq key "trip_vesc") (eq key "t_day_pos"))
        (setq i (+ i 1))
    })
    (setq rec-sequence (+ rec-sequence 1))
    (setq rec-rate settings-log-hz)
    (setq rec-peak 0.0)
    (setq rec-started (systime))
    (setq rec-last-motion rec-started)
    (setq rec-origin (list (second stats-moving) stats-wh-local stats-regen-local
        (first stats-moving) stats-ah-local stats-ah-regen))
    (rec-send nil)
    (log-start -2 (length fields) rec-rate true false)
    (setq rec-running true)
    (setq rec-show-saved nil)
    (setq rec-error nil)
})

(defun rec-remove (item)
    (and item (eq item (rec-read-trip (second item))) (f-rm (second item))))

(defun rec-end () {
    (var delay (+ 0.08 (/ 1.0 rec-rate)))
    (rec-send true)
    (sleep delay)
    (log-stop -2)
    (sleep delay)
    (setq rec-running nil)
    (rec-scan)
    (if (or (not rec-history) (!= (first (first rec-history)) rec-sequence))
        (exit-error 'save-failed))
    (if (> (length rec-history) settings-log-keep) {
        (loopforeach item (drop rec-history settings-log-keep) (rec-remove item))
        (rec-scan)
    })
})

(defun rec-load-preview (item) {
    (var start (ix (ix item 2) 7))
    (var bytes (- (ix item 3) start))
    (var points nil)
    (setq rec-file (f-open (second item) "rb"))
    (if rec-file {
        (var next start)
        (looprange i 0 48 {
            (var pos (+ start (* i (/ bytes 48))))
            (if (> pos next) {
                (f-seek rec-file pos)
                (f-readline rec-file 1536)
            })
            (var row (rec-read-row))
            (setq next (f-tell rec-file))
            (if (and row (= (str-to-i (first row)) (first item))) {
                (var valid (and (> (str-len (ix row 23)) 0) (> (str-len (ix row 24)) 0)))
                (var point (if valid (cons (* 1.0e7 (str-to-f (ix row 23)))
                    (* 1.0e7 (str-to-f (ix row 24))))))
                (setq points (cons point points))
            })
        })
        (rec-close)
    })
    (setq rec-preview (cons (first item) (reverse points)))
})

(defun rec-delete (item) {
    (var index rec-selected)
    (var removed (and (eq item (ix rec-history index)) (rec-remove item)))
    (setq rec-preview nil)
    (rec-scan)
    (setq rec-selected (if rec-history (clamp index 0 (- (length rec-history) 1)) 0))
    (notify (if removed '(0x006642 "Trip" "Deleted") '(0xBE1026 "Trip" "Not deleted")))
})

(defun rec-step () {
    (var command rec-command)
    (setq rec-command nil)
    (var deletion rec-delete-request)
    (setq rec-delete-request nil)
    (setq demo-active (and (< (get-bms-val 'bms-msg-age) 5.0)
        (= (get-bms-val 'bms-can-id) 4) (eq (get-bms-val 'bms-status) "D35DEMO")))
    (var moving (and (speed-live) (>= (abs (speed-kmh)) 2.0)))
    (if moving (setq rec-last-motion (systime)) (setq rec-hold nil))

    (cond
        ((and rec-running (or
            (eq command 'stop)
            (>= (* rec-rate (secs-since rec-started)) 262144)
            (and settings-log-auto (> (secs-since rec-last-motion) 60.0)))) {
            (setq rec-hold (eq command 'stop))
            (rec-end)
            (if (eq command 'stop) (notify '(0x174A87 "Trip log" "Saved")))
        })
        (rec-running {
            (if (not (recent rec-last-check 5.0)) {
                (rec-refresh-space)
                (if (or (not rec-free) (< rec-free 16)) (exit-error 'low-space))
            })
            (if (>= (secs-since rec-last-at) (/ 0.5 rec-rate)) (rec-send nil))
        })
        (deletion (rec-delete deletion))
        ((or (eq command 'start)
            (and settings-log-auto (not demo-active) moving (not rec-hold) (not rec-error))) {
            (rec-begin)
            (if (eq command 'start) (notify '(0x006642 "Trip log" "Started")))
        })
        ((not (recent rec-last-check 30.0))
            (if (and rec-ready rec-free) (rec-refresh-space) (rec-scan)))
        ((and (eq (ix pages page-now) page-history) (ix rec-history rec-selected)
            (not-eq (first rec-preview) (first (ix rec-history rec-selected))))
            (rec-load-preview (ix rec-history rec-selected))))
})

(defun rec-failed (reason) {
    (if rec-running (trap (log-stop -2)))
    (trap (rec-close))
    (setq rec-running nil)
    (setq rec-ready nil)
    (setq rec-last-check (systime))
    (setq rec-error reason)
    (notify (if (eq reason 'low-space) '(0xBE1026 "Storage" "Low space") '(0xBE1026 "Trip log" "Unavailable")))
})

(defun recorder-thread () {
    (match (trap (rec-scan))
        ((exit-error (? reason)) (rec-failed reason))
        (_ nil))
    (loopwhile t {
        (match (trap (rec-step))
            ((exit-error (? reason)) (rec-failed reason))
            (_ nil))
        (sleep (rec-interval))
    })
})

@const-end
