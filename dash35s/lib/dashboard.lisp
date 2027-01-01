@const-start

(def notify-message nil)
(def notify-ts 0)
(def notice-cache nil)
(def notice-palette nil)
(def notice-text nil)

(defun notify (message) {
    (setq notify-ts (systime))
    (setq notify-message message)
})

(defun dashboard-message ()
    (cond
        ((and (sid-live 25) motor-bad) '(0xBE1026 "MOTOR CONFIG" "ERROR"))
        ((and (trip-live) (> stats-fault-code 0))
            (list 0xBE1026 "ESC ERROR" (str-from-n stats-fault-code "#%d")))
        ((and (temps-live) (>= stats-temp-esc settings-esc-hot)) '(0xBE1026 "ESC TEMP" "HIGH"))
        ((and (temps-live) (>= stats-temp-motor settings-motor-hot)) '(0xBE1026 "MOTOR TEMP" "HIGH"))
        ((and (battery-temp-live) (>= stats-temp-battery settings-batt-hot)) '(0xBE1026 "BATTERY TEMP" "HIGH"))
        ((and (> settings-batt-low 0) (soc-live) (not (and battery-a-connected battery-a-charging))
            (<= (battery-soc-percent) settings-batt-low)) '(0xBE1026 "BATTERY" "LOW"))
        ((and (sid-live 25) service-mode) '(0x804000 "SERVICE" "MODE"))
        ((and notify-message (recent notify-ts 3.0)) notify-message)))

(defun dashboard-draw-message (message view) {
    (var (bg title detail) message)
    (if (not-eq message notice-cache) {
        (setq notice-palette (colors-make-aa bg 0xFFFFFF 4))
        (setq notice-text (str-merge title " " detail))
        (setq notice-cache message)
    })
    (cond
        ((eq view page-ride) {
            (img-rectangle dashboard-frame 156 52 168 48 bg '(filled) '(rounded 8))
            (ttf-txt-center title font-16 dashboard-frame notice-palette 69)
            (ttf-txt-center detail font-24 dashboard-frame notice-palette 93)
        })
        ((eq view page-settings) {
            (img-rectangle dashboard-frame 0 300 480 20 bg '(filled))
            (ttf-txt-center notice-text font-16 dashboard-frame notice-palette 316)
        })
        ((eq view page-bms) {
            (img-rectangle dashboard-frame 156 49 168 20 bg '(filled) '(rounded 4))
            (ttf-txt-center notice-text font-16 dashboard-frame notice-palette 65)
        })
        (t {
            (img-rectangle dashboard-frame 156 55 168 30 bg '(filled) '(rounded 6))
            (ttf-txt-center notice-text font-16 dashboard-frame notice-palette 76)
        }))
    (setq dashboard-dirty true)
})

(defun dashboard-header-state ()
    (list
        (and (sid-live 30) indicate-l-on)
        (and (sid-live 30) indicate-r-on)
        (and (sid-live 30) highbeam-on)
        (and (sid-live 31) kickstand-down)
        drive-mode
        (if (trip-live) stats-fault-code 0)
        (if (temps-live) stats-temp-esc -200)
        (if (battery-temp-live) stats-temp-battery -200)
        (if (temps-live) stats-temp-motor -200)
        light-on
        (round (secs-since 0))
        date-time
        (round (cond
            (temp-ambient-rx temp-ambient)
            ((and (< (get-bms-val 'bms-msg-age) 5.0) (> (get-bms-val 'bms-temp-adc-num) 4))
                (get-bms-val 'bms-temps-adc 4))
            (t -300.0)))))

(def dashboard-frame nil)
(def dashboard-dirty nil)
(def dashboard-slide nil)
(def dashboard-slide-source nil)
(def dashboard-slide-band nil)

(defun dashboard-compose-slide-band (y distance direction fixed-top) {
    (img-blit dashboard-slide-band dashboard-slide-source (* (- direction) distance) (- y) -1)
    (img-blit dashboard-slide-band dashboard-frame (* direction (- 480 distance)) (- y) -1)
    (if (< y fixed-top)
        (bufcpy dashboard-slide-band 5 dashboard-frame (+ 5 (* 960 y))
            (* 960 (clamp (- fixed-top y) 0 80))))
    (if (and (= fixed-top 49) (= y 240))
        (bufcpy dashboard-slide-band (+ 5 (* 960 74)) dashboard-frame (+ 5 (* 960 314)) (* 960 6)))
})

(defun dashboard-start-slide (direction fixed-top) {
    (if (not dashboard-slide-source)
        (match (trap (list
            (img-buffer dm-pool 'rgb565 480 320)
            (img-buffer dm-pool 'rgb565 480 80)))
            ((exit-ok ((? source) (? band))) {
                (setq dashboard-slide-source source)
                (setq dashboard-slide-band band)
            })
            (_ nil)))
    (if dashboard-slide-source {
        (if dashboard-slide
            (looprange i 0 4 {
                (var y (* 80 i))
                (dashboard-compose-slide-band y (ix dashboard-slide 3)
                    (second dashboard-slide) (ix dashboard-slide 2))
                (bufcpy dashboard-slide-source (+ 5 (* 960 y)) dashboard-slide-band 5 76800)
            })
            (img-blit dashboard-slide-source dashboard-frame 0 0 -1))
        (setq dashboard-slide (list (systime) direction fixed-top 0))
    })
})

(defun dashboard-present () {
    (if dashboard-slide {
        (var progress (/ (secs-since (first dashboard-slide)) 0.22))
        (if (>= progress 1.0) {
            (setq dashboard-slide nil)
            (disp-render dashboard-frame 0 0)
        } {
            (var distance (to-i (* 480 (ease-in-out progress))))
            (var direction (second dashboard-slide))
            (var fixed-top (ix dashboard-slide 2))
            (looprange i 0 4 {
                (var y (* 80 i))
                (dashboard-compose-slide-band y distance direction fixed-top)
                (disp-render dashboard-slide-band 0 y)
            })
            (setix dashboard-slide 3 distance)
        })
    } (if dashboard-dirty (disp-render dashboard-frame 0 0)))
    (setq dashboard-dirty nil)
})

(defun dashboard-compose (image x y) {
    (img-blit dashboard-frame image x y -1)
    (setq dashboard-dirty true)
})

(defun view-render-icon (image x y colors) {
    (img-blit dashboard-frame image x y -1 (list 'palette colors))
    (setq dashboard-dirty true)
})

(defun dashboard-header-logo ()
    (view-render-icon img-vesc 16 7 colors-vesc))

(defun dashboard-draw-header (state changed redraw-static mode-buffer status-buffer) {
    (if redraw-static (dashboard-header-logo))

    (if (ix changed 0)
        (view-render-icon img-indicator-l 70 12 (cond
            ((not (icon-on 0)) colors-hidden)
            ((ix state 0) colors-green-icon)
            (t colors-dim-icon))))

    (if (ix changed 5)
        (view-render-icon img-warning 124 11 (cond
            ((not (icon-on 4)) colors-hidden)
            ((!= (ix state 5) 0) colors-red-icon)
            (t colors-dim-icon))))

    (if (or (ix changed 2) (ix changed 9))
        (cond
            ((not (icon-on 1)) {
                (view-render-icon img-highbeam 175 14 colors-hidden)
                (view-render-icon img-lowbeam 175 14 colors-hidden)
            })
            ((if light-on-is-highbeam (ix state 9) (ix state 2))
                (view-render-icon img-highbeam 175 14 colors-blue-icon))
            ((or light-on-is-highbeam (ix state 9))
                (view-render-icon img-lowbeam 175 14 colors-green-icon))
            (t (view-render-icon img-lowbeam 175 14 colors-dim-icon))))

    (if (ix changed 3)
        (view-render-icon img-kickstand 278 14 (cond
            ((not (icon-on 2)) colors-hidden)
            ((ix state 3) colors-red-icon)
            (t colors-dim-icon))))

    (if (or (ix changed 6) (ix changed 7) (ix changed 8))
        (cond
            ((not (icon-on 3)) {
                (view-render-icon img-temp-e 323 10 colors-hidden)
                (view-render-icon img-temp-b 323 10 colors-hidden)
                (view-render-icon img-temp-m 323 10 colors-hidden)
            })
            ((>= (ix state 6) settings-esc-hot) (view-render-icon img-temp-e 323 10 colors-red-icon))
            ((>= (ix state 7) settings-batt-hot) (view-render-icon img-temp-b 323 10 colors-red-icon))
            ((>= (ix state 8) settings-motor-hot) (view-render-icon img-temp-m 323 10 colors-red-icon))
            (t (view-render-icon img-temp-b 323 10 colors-dim-icon))))

    (if (ix changed 1)
        (view-render-icon img-indicator-r 374 12 (cond
            ((not (icon-on 0)) colors-hidden)
            ((ix state 1) colors-green-icon)
            (t colors-dim-icon))))

    (if (ix changed 4) {
        (var gear (match (ix state 4)
            (0 "R")
            (2 "1")
            (3 "2")
            (4 "3")
            (_ "N")))
        (img-clear mode-buffer color-bg)
        (ttf-txt-center gear font-48 mode-buffer colors-text-aa)
        (dashboard-compose mode-buffer 223 8)
    })

    (if (and (not splash-active) (or (ix changed 10) (ix changed 11))) {
        (img-clear status-buffer color-bg)
        (var date (ix state 11))
        (var seconds (if (not date) (to-i (ix state 10))))
        (var hh (if date (to-i (ix date 4)) (mod (/ seconds 3600) 24)))
        (var mm (if date (to-i (ix date 5)) (mod (/ seconds 60) 60)))
        (var time (str-merge (str-from-n hh "%02d:") (str-from-n mm "%02d")))
        (ttf-txt-center time font-16 status-buffer colors-text-aa)
        (dashboard-compose status-buffer 425 9)
    })

    (if (ix changed 12) {
        (var temp (to-i (ix state 12)))
        (img-clear status-buffer color-bg)
        (var label (if (> temp -200)
            (str-merge (str-from-n (to-i (u-temp (to-float temp))) "%d ") (u-temp-str))
            "---"))
        (ttf-txt-center label font-16 status-buffer colors-text-aa)
        (dashboard-compose status-buffer 425 26)
    })
})

(def page-buffer nil)
(def page-last-state nil)

(defun dashboard-page-buffer () {
    (if (not page-buffer) (setq page-buffer (img-buffer dm-pool 'rgb565 480 271)))
    page-buffer
})

(defun page-number (value format)
    (str-from-n (to-float value) format))

(defun page-show (state draw force) {
    (if (or force (not-eq state page-last-state)) {
        (img-clear (dashboard-page-buffer) color-bg)
        (draw state)
        (dashboard-compose page-buffer 0 49)
        (setq page-last-state state)
    })
})

(defun page-right (buffer right baseline palette font text) {
    (var width (first (ttf-text-dims font text)))
    (ttf-text buffer (- right width) baseline palette font text)
})

(defun page-value (buffer x y number unit font palette) {
    (ttf-text buffer x y palette font number)
    (var width (first (ttf-text-dims font number)))
    (ttf-text buffer (+ x width 5) y colors-muted-aa font-16 unit)
})

(defun page-metric (x baseline label number unit font palette) {
    (ttf-text page-buffer x (- baseline (if (eq font font-32) 31 25))
        colors-muted-aa font-16 label)
    (page-value page-buffer x baseline number unit font palette)
})

(defun dashboard-navigation (page) {
    (var left (- 240 (* page-num 7)))
    (img-rectangle dashboard-frame 0 314 480 6 color-bg '(filled))
    (looprange i 0 page-num {
        (var center (+ left (* i 14) 7))
        (if (= i page)
            (img-rectangle dashboard-frame (- center 5) 316 10 3 color-accent '(filled) '(rounded 1))
            (img-rectangle dashboard-frame (- center 2) 316 4 3 color-border '(filled) '(rounded 1)))
    })
    (if rec-running (img-rectangle dashboard-frame 436 316 20 3 color-battery-low '(filled)))
    (setq dashboard-dirty true)
})

(defun page-heading (title subtitle) {
    (ttf-text page-buffer 22 28 colors-accent-aa font-16 title)
    (page-right page-buffer 458 28 colors-muted-aa font-16 subtitle)
    (img-line page-buffer 22 39 458 39 color-track)
})

(defun page-data-row (y label value palette) {
    (ttf-text page-buffer 22 y colors-muted-aa font-16 label)
    (page-right page-buffer 458 y palette font-16 value)
})

(def pages nil)

(defun settings-apply-pages () {
    (var in-menu (and pages (= page-now page-num)))
    (var view (ix pages (if in-menu settings-return-page page-now)))
    (var available (list page-ride page-trip page-statistics page-bms))
    (var enabled nil)

    (looprange i 0 (length available)
        (if (!= 0 (bitwise-and settings-page-mask (shl 1 i)))
            (setq enabled (cons (ix available i) enabled))))
    (setq enabled (if enabled (reverse enabled) (list page-ride)))
    (if (and config-map-enabled settings-map-page settings-gnss) (setq enabled (append enabled (list page-map))))

    (var extras (list page-energy page-history page-diagnostics))
    (looprange i 0 (length extras)
        (if (!= 0 (bitwise-and settings-extra-mask (ix settings-extra-bits i)))
            (setq enabled (append enabled (list (ix extras i))))))

    (var count (length enabled))
    (var with-settings (append enabled (list page-settings)))
    (var page 0)
    (looprange i 0 count
        (if (eq view (ix enabled i)) (setq page i)))
    ; The other threads use these together
    (atomic
        (setq page-num count)
        (setq pages with-settings)
        (setq page-now (if in-menu count page))
        (if in-menu (setq settings-return-page page)))
})

(defun dashboard-thread () {
    (var mode-buffer (img-buffer dm-pool 'rgb565 34 40))
    (var status-buffer (img-buffer dm-pool 'rgb565 46 17))
    (var update-state (map (fn (value) t) (dashboard-header-state)))
    (var state-last nil)
    (var previous-view nil)
    (var previous-page 0)
    (var previous-tab nil)
    (var previous-selection nil)
    (var previous-background nil)
    (var previous-banner nil)
    (var previous-log nil)
    (var page-sampled-at 0)
    (if (not dashboard-frame)
        (setq dashboard-frame (img-buffer dm-pool 'rgb565 480 320)))
    (setq dashboard-slide nil)
    (img-clear dashboard-frame color-bg)

    (loopwhile t {
        (var page page-now)
        (var view (ix pages page))
        (var is-ride (eq view page-ride))
        (var is-map (eq view page-map))
        (var is-settings (eq view page-settings))
        (var view-changed (not-eq view previous-view))
        (var tab (if is-settings settings-section))
        (var selection (if is-settings settings-row))
        (var tab-changed (and is-settings (not view-changed) (not-eq tab previous-tab)))
        (var selection-changed (and is-settings (not-eq selection previous-selection)))
        ; Another thread can change color-bg while a frame is drawn, which has to be seen in the next one
        (var background color-bg)
        (var background-changed (not-eq background previous-background))
        (var header-restored (and (eq previous-view page-settings) (not is-settings)))
        (var redraw-header (or view-force-static background-changed header-restored (not state-last)))
        (var banner (dashboard-message))
        (var banner-changed (not-eq banner previous-banner))
        (var redraw-page (or view-force-pages view-changed tab-changed background-changed
            (and previous-banner (not banner))))
        (setq view-force-static false)
        (setq view-force-pages false)

        (if (and previous-view (or view-changed tab-changed)) {
            (var direction (cond
                (tab-changed {
                    (var count (length settings-sections))
                    (if (= (mod (+ tab (- previous-tab) count) count) 1) 1 -1)
                })
                (is-settings 1)
                (header-restored -1)
                ((<= (mod (+ page (- previous-page) page-num) page-num) (/ page-num 2)) 1)
                (t -1)))
            (var fixed-top (cond
                (tab-changed 59)
                ((or is-settings header-restored) 0)
                (t 49)))
            (dashboard-start-slide direction fixed-top)
        })
        (if (and history-confirm (not-eq view page-history)) (setq history-confirm nil))
        (if (and (eq previous-view page-map) (not is-map)) (map-leave))
        (if (or background-changed header-restored) {
            (img-clear dashboard-frame color-bg)
            (setq dashboard-dirty true)
        })

        (if is-ride (ride-track-current))
        (if (and view (or redraw-page is-ride is-map selection-changed
            (and is-settings settings-focus-at)
            (>= (secs-since page-sampled-at) 0.16))) {
            (view redraw-page)
            (setq page-sampled-at (systime))
        })

        (if (not is-settings) {
            (var current-state (dashboard-header-state))
            (looprange i 0 (length update-state)
                (setix update-state i (or redraw-header
                    (not-eq (ix state-last i) (ix current-state i)))))
            (setq state-last current-state)
            (dashboard-draw-header state-last update-state redraw-header mode-buffer status-buffer)
            (if (or dashboard-dirty (not-eq rec-running previous-log))
                (dashboard-navigation page))
            (setq previous-log rec-running)
        })

        (if (and banner (or dashboard-dirty banner-changed)) (dashboard-draw-message banner view))
        (dashboard-present)

        (setq previous-view view)
        (setq previous-page page)
        (setq previous-tab tab)
        (setq previous-selection selection)
        (setq previous-background background)
        (setq previous-banner banner)
        (sleep (cond
            ((or dashboard-slide (and is-settings settings-focus-at)) 0.018)
            (is-map 0.04)
            (is-ride 0.05)
            (t 0.08)))
    })
})

@const-end
