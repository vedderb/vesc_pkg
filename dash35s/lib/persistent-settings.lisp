(def settings-units-metric config-metric-speeds)
(def settings-temps-metric config-metric-temps)
(def settings-gnss config-gnss-enabled)
(def settings-gps-speed config-gnss-use-speed)
(def settings-batt-low config-battery-low)
(def settings-batt-hot config-battery-hot)
(def settings-esc-hot config-esc-hot)
(def settings-motor-hot config-motor-hot)
(def settings-bl-bright bl-lvl-bright)
(def settings-bl-dim bl-lvl-dim)
(def settings-slot-order 228)

(def drive-mode-num 5)
(def settings-page-mask 0xF)
(def settings-setting-mask 0xF)

(def btn-actions-short (list 1 4 5 6))
(def btn-actions-long (list 3 8 0 7))
(def btn-actions-double (list 2 0 0 0))

(def settings-esc-mode config-esc-mode)
(def settings-esc-id config-esc-id)
(def settings-icon-mask 0x3F)

(def default-settings-slots config-slots)
(def settings-slots default-settings-slots)
(def settings-slot-modes (list 0 0 0 0))
(def settings-splash config-splash)
(def settings-slot-mins (list 0.0 0.0 0.0 0.0))
(def settings-slot-maxs (list 100.0 100.0 100.0 100.0))

(def settings-focus-ride config-focus-ride)
(def settings-extra-bits '(1 4 8))
(def settings-extra-mask 13)
(def settings-map-page true)
(def settings-log-auto config-log-auto)
(def settings-log-hz config-log-hz)
(def settings-log-keep config-log-keep)
(def settings-redraw false)

(def setting-list-page1 nil)
(def setting-step-page1 nil)
(def setting-lim-page1 nil)
(def setting-label-page1 nil)
(def setting-fmt-page1 nil)

@const-start

(def eeprom-addrs '(
    (ver-code  . (0 i))

    (whl-active . (11 i))
    (whl-start . (12 f))
    (whl-end . (13 f))
    (whl-kd . (14 f))

    (units-metric . (15 i))
    (temps-metric . (16 i))
    (batt-hot . (17 f))
    (esc-hot . (18 f))
    (motor-hot . (19 f))
    (bl-bright . (20 i))
    (bl-dim . (21 i))

    (drive-modes . (22 i))
    (page-mask . (23 i))
    (setting-mask . (24 i))

    (btn0-short . (25 i))
    (btn1-short . (26 i))
    (btn2-short . (27 i))
    (btn3-short . (28 i))
    (btn0-long . (29 i))
    (btn1-long . (30 i))
    (btn2-long . (31 i))
    (btn3-long . (32 i))

    (esc-mode . (33 i))
    (esc-id . (34 i))

    (icon-mask . (52 i))

    (col-accent . (55 i))
    (col-text . (56 i))

    (slot-0 . (57 i))
    (slot-1 . (58 i))
    (slot-2 . (59 i))
    (slot-3 . (60 i))

    (slot-col-0 . (61 i))
    (slot-col-1 . (62 i))
    (slot-col-2 . (63 i))
    (slot-col-3 . (64 i))
    (slot-mode-0 . (65 i))
    (slot-mode-1 . (66 i))
    (slot-mode-2 . (67 i))
    (slot-mode-3 . (68 i))
    (slot-min-0 . (69 f))
    (slot-min-1 . (70 f))
    (slot-min-2 . (71 f))
    (slot-min-3 . (72 f))
    (slot-max-0 . (73 f))
    (slot-max-1 . (74 f))
    (slot-max-2 . (75 f))
    (slot-max-3 . (76 f))

    (splash-en . (78 i))

    (btn0-double . (81 i))
    (btn1-double . (82 i))
    (btn2-double . (83 i))
    (btn3-double . (84 i))
    (ui-theme . (86 i))
    (ui-slot-order . (87 i))
    (col-bg . (90 i))
    (col-drive . (91 i))
    (col-regen . (92 i))
    (btn-middle-version . (94 i))
    (local-auto . (95 i))
    (local-hz . (96 i))
    (local-keep . (97 i))
    (extra-mask . (98 i))
    (map-page . (99 i))
    (focus-ride . (100 i))
    (ui-accent . (102 i))
    (gnss-enabled . (103 i))
    (gps-speed . (104 i))
    (batt-low . (105 i))
))

(defun print-settings ()
    (loopforeach it eeprom-addrs
        (print (list (first it) (read-setting (first it))))))

(def settings-version 55i32)

(defun read-setting (name)
    (match (assoc eeprom-addrs name)
        (((? addr) i) (eeprom-read-i addr))
        (((? addr) f) (eeprom-read-f addr))
        (((? addr) b) (!= (eeprom-read-i addr) 0))
        (_ nil)))

(defun write-setting (name val)
    (match (assoc eeprom-addrs name)
        (((? addr) i) (eeprom-store-i addr val))
        (((? addr) f) (eeprom-store-f addr val))
        (((? addr) b) (eeprom-store-i addr (if val 1 0)))
        (_ nil)))

(def setting-catalog '(
    (whl-active   "Wheelie EN"  "%d"       1     0    1)
    (whl-start    "Angle Start" "%.1f deg" 0.5   0.0  55.0)
    (whl-end      "Angle End"   "%.1f deg" 0.5   0.0  55.0)
    (whl-kd       "Damping"     "%.3f"     0.001 0.0  0.2)
    (bl-bright    "BL Normal %" "%d"       1     1    100)
    (bl-dim       "BL Dimmed %" "%d"       1     1    100)
    (batt-hot     "Batt Warn"   "%.0f C"   1.0   0.0  200.0)
    (esc-hot      "ESC Warn"    "%.0f C"   1.0   0.0  200.0)
    (motor-hot    "Motor Warn"  "%.0f C"   1.0   0.0  200.0)
    (units-metric "Metric Spd"  "%d"       1     0    1)
    (temps-metric "Metric Tmp"  "%d"       1     0    1)
))

(def setting-catalog-max 6)

(defun setting-clamp (v lo hi dflt)
    (if (or (eq v nil) (not (= v v)) (< v lo) (> v hi)) dflt v))

(defun setting-flag (name dflt) {
    (var v (read-setting name))
    (cond
        ((eq v nil) dflt)
        ((= v 1) true)
        ((= v 0) false)
        (t dflt))
})

(defun settings-load () {
    (setq settings-units-metric (setting-flag 'units-metric config-metric-speeds))
    (setq settings-temps-metric (setting-flag 'temps-metric config-metric-temps))
    (setq settings-gnss (setting-flag 'gnss-enabled config-gnss-enabled))
    (setq settings-gps-speed (setting-flag 'gps-speed config-gnss-use-speed))
    (setq settings-batt-low (setting-clamp (read-setting 'batt-low) 0 100 config-battery-low))
    (setq settings-batt-hot (setting-clamp (read-setting 'batt-hot) 0.0 200.0 config-battery-hot))
    (setq settings-esc-hot (setting-clamp (read-setting 'esc-hot) 0.0 200.0 config-esc-hot))
    (setq settings-motor-hot (setting-clamp (read-setting 'motor-hot) 0.0 200.0 config-motor-hot))
    (setq settings-bl-bright (setting-clamp (read-setting 'bl-bright) 1 100 bl-lvl-bright))
    (setq settings-bl-dim (setting-clamp (read-setting 'bl-dim) 1 100 bl-lvl-dim))
    (setq drive-mode-num (setting-clamp (read-setting 'drive-modes) 2 5 5))
    (setq settings-page-mask (setting-clamp (read-setting 'page-mask) 1 0xF 0xF))
    (setq settings-setting-mask (setting-clamp (read-setting 'setting-mask) 0 0x7FF 0xF))

    (var read-action (fn (name) (setting-clamp (read-setting name) 0 9 0)))
    (setq btn-actions-short (map read-action '(btn0-short btn1-short btn2-short btn3-short)))
    (setq btn-actions-long (map read-action '(btn0-long btn1-long btn2-long btn3-long)))
    (setq btn-actions-double (map read-action '(btn0-double btn1-double btn2-double btn3-double)))

    (setq settings-esc-mode (setting-clamp (read-setting 'esc-mode) 0 2 config-esc-mode))
    (setq settings-esc-id (setting-clamp (read-setting 'esc-id) 0 253 config-esc-id))
    (setq settings-icon-mask (setting-clamp (read-setting 'icon-mask) 0 0x3F 0x3F))
    (setq settings-focus-ride (setting-flag 'focus-ride config-focus-ride))
    (setq settings-extra-mask (bitwise-and 13 (setting-clamp (read-setting 'extra-mask) 0 15 13)))
    (setq settings-map-page (setting-flag 'map-page true))
    (setq settings-log-auto (setting-flag 'local-auto config-log-auto))
    (setq settings-log-hz (setting-clamp (read-setting 'local-hz) 1 10 config-log-hz))
    (setq settings-log-keep (setting-clamp (read-setting 'local-keep) 1 32 config-log-keep))
    (setq settings-splash (setting-flag 'splash-en config-splash))
    (setq color-theme (setting-clamp (read-setting 'ui-theme) 0 1 config-theme))
    (setq accent-index (setting-clamp (read-setting 'ui-accent) 0 (- (length accent-names) 1) config-accent))

    (var order (setting-clamp (read-setting 'ui-slot-order) 0 255 228))
    (var mask 0)
    (looprange i 0 4
        (setq mask (bitwise-or mask (shl 1 (bitwise-and (shr order (* 2 i)) 3)))))
    (setq settings-slot-order (if (= mask 15) order 228))
    (setq settings-slots (map (fn (n) (setting-clamp (read-setting n) 0 17 0))
        '(slot-0 slot-1 slot-2 slot-3)))
    (setq settings-slot-modes (map (fn (n) (setting-clamp (read-setting n) 0 1 0))
        '(slot-mode-0 slot-mode-1 slot-mode-2 slot-mode-3)))
    (setq settings-slot-mins (map (fn (n) (setting-clamp (read-setting n) -1000.0 10000.0 0.0))
        '(slot-min-0 slot-min-1 slot-min-2 slot-min-3)))
    (setq settings-slot-maxs (map (fn (n) (setting-clamp (read-setting n) -1000.0 10000.0 100.0))
        '(slot-max-0 slot-max-1 slot-max-2 slot-max-3)))

    ; Neutral, as mode 0 is reverse
    (if (>= drive-mode drive-mode-num) (mode-set 1))
})

(defun settings-slot-at (position)
    (bitwise-and (shr settings-slot-order (* 2 position)) 3))

(defun settings-build () {
    (var names nil)
    (var steps nil)
    (var lims nil)
    (var labels nil)
    (var fmts nil)
    (var shown 0)

    (looprange i 0 (length setting-catalog) {
        (var row (ix setting-catalog i))
        (if (and (!= 0 (bitwise-and settings-setting-mask (shl 1 i)))
            (< shown setting-catalog-max)) {
            (setq names (cons (ix row 0) names))
            (setq labels (cons (ix row 1) labels))
            (setq fmts (cons (ix row 2) fmts))
            (setq steps (cons (ix row 3) steps))
            (setq lims (cons (list (ix row 4) (ix row 5)) lims))
            (setq shown (+ shown 1))
        })
    })

    (setq setting-list-page1 (reverse names))
    (setq setting-label-page1 (reverse labels))
    (setq setting-fmt-page1 (reverse fmts))
    (setq setting-step-page1 (reverse steps))
    (setq setting-lim-page1 (reverse lims))
    (setq setting-num shown)
    (if (>= setting-now shown) (setq setting-now 0))
})

(defun settings-apply-units () {
    (setq view-force-static true)
    (setq view-force-pages true)
    (def settings-units-speeds (if settings-units-metric '(kmh . "km/h") '(mph . "MPH")))
    (def settings-units-temps (if settings-temps-metric '(celsius . "C") '(fahrenheit . "F")))
})

(defun icon-on (n)
    (!= 0 (bitwise-and settings-icon-mask (shl 1 n))))

(defun settings-reload () {
    (settings-load)
    (settings-build)
    (settings-apply-units)
    (settings-apply-pages)
    (setq settings-redraw true)
})

(defun settings-set (name val) {
    (write-setting name val)
    (settings-reload)
})

(defun settings-apply-visual () {
    (setq settings-redraw false)
    (colors-build)
    (setq view-force-static true)
    (setq view-force-pages true)
    (disp-set-bl (if backlight-dim settings-bl-dim settings-bl-bright))
})

(defun restore-settings () {
    (write-setting 'whl-active 0)
    (write-setting 'whl-start 20)
    (write-setting 'whl-end 43)
    (write-setting 'whl-kd 0.005)

    (write-setting 'units-metric (if config-metric-speeds 1 0))
    (write-setting 'temps-metric (if config-metric-temps 1 0))
    (write-setting 'gnss-enabled (if config-gnss-enabled 1 0))
    (write-setting 'gps-speed (if config-gnss-use-speed 1 0))
    (write-setting 'batt-low config-battery-low)
    (write-setting 'batt-hot config-battery-hot)
    (write-setting 'esc-hot config-esc-hot)
    (write-setting 'motor-hot config-motor-hot)
    (write-setting 'bl-bright bl-lvl-bright)
    (write-setting 'bl-dim bl-lvl-dim)

    (write-setting 'drive-modes 5)
    (write-setting 'page-mask 0xF)
    (write-setting 'setting-mask 0xF)

    (write-setting 'btn0-short 1)
    (write-setting 'btn1-short 4)
    (write-setting 'btn2-short 5)
    (write-setting 'btn3-short 6)
    (write-setting 'btn0-long 3)
    (write-setting 'btn1-long 8)
    (write-setting 'btn2-long 0)
    (write-setting 'btn3-long 7)

    (write-setting 'esc-mode config-esc-mode)
    (write-setting 'esc-id config-esc-id)

    (write-setting 'icon-mask 0x3F)
    (write-setting 'splash-en (if config-splash 1 0))

    (write-setting 'ui-accent config-accent)
    (write-setting 'ui-theme config-theme)
    (write-setting 'ui-slot-order 228)

    (looprange i 0 4 {
        (write-setting (ix '(slot-0 slot-1 slot-2 slot-3) i) (ix default-settings-slots i))
        (write-setting (ix '(slot-col-0 slot-col-1 slot-col-2 slot-col-3) i) 0xfbfcfc)
        (write-setting (ix '(slot-mode-0 slot-mode-1 slot-mode-2 slot-mode-3) i) 0)
        (write-setting (ix '(slot-min-0 slot-min-1 slot-min-2 slot-min-3) i) 0.0)
        (write-setting (ix '(slot-max-0 slot-max-1 slot-max-2 slot-max-3) i) 100.0)
    })

    (write-setting 'btn0-double 2)
    (write-setting 'btn1-double 0)
    (write-setting 'btn2-double 0)
    (write-setting 'btn3-double 0)
    (write-setting 'btn-middle-version 1)
    (write-setting 'focus-ride (if config-focus-ride 1 0))
    (write-setting 'extra-mask 13)
    (write-setting 'map-page 1)
    (write-setting 'local-auto (if config-log-auto 1 0))
    (write-setting 'local-hz config-log-hz)
    (write-setting 'local-keep config-log-keep)
    (write-setting 'ver-code settings-version)
    (print "Settings Restored!")
})

(if (not-eq (read-setting 'ver-code) settings-version) (restore-settings))

(loopforeach name '(btn0-double btn1-double btn2-double btn3-double)
    (if (eq (read-setting name) nil) (write-setting name 0)))

(if (not-eq (read-setting 'btn-middle-version) 1i32) {
    (if (and (eq (read-setting 'btn1-short) 5i32) (eq (read-setting 'btn2-short) 4i32)) {
        (write-setting 'btn1-short 4)
        (write-setting 'btn2-short 5)
    })
    (write-setting 'btn-middle-version 1)
})
