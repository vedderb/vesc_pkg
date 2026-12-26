
(def standalone-active false)
(def standalone-esc-id -1)
(def dash-esc-last 0)

@const-start

(def dash-esc-timeout 3.0)

(defun standalone-pick-esc ()
    (if (> settings-esc-id 0) settings-esc-id {
        (var best -1)
        (loopforeach id (can-list-devs)
            (if (and (< (can-msg-age id 1) 2.0) (or (< best 0) (< id best)))
                (setq best id)))
        best
    }))

(defun standalone-should-run ()
    (cond
        ((= settings-esc-mode 1) false)
        ((= settings-esc-mode 2) true)
        (t (> (secs-since dash-esc-last) dash-esc-timeout))))

(defun standalone-sample (id) {
    (def stats-kmh (/ (abs (canget-rpm id)) 1000.0)) ; See speed-erpm
    (def stats-duty (canget-duty id))
    (def stats-vin (canget-vin id))
    (def stats-temp-esc (canget-temp-fet id))
    (def stats-temp-motor (canget-temp-motor id))

    (var i-in (canget-current-in id))
    (def stats-amps-now i-in)
    (def stats-kw (/ (* i-in stats-vin) 1000.0))

    (setq stats-speed-at (systime))

    (if (and (> (get-bms-val 'bms-cell-num) 0) (< (get-bms-val 'bms-msg-age) 5.0)) {
        (def stats-battery-soc (get-bms-val 'bms-soc))
        (def stats-battery-ah (get-bms-val 'bms-ah-cnt))
        (if (> (get-bms-val 'bms-temp-adc-num) 2) {
            (def stats-temp-battery (get-bms-val 'bms-temps-adc 2))
            (setq stats-batt-temp-at (systime))
        })
    })

    (def stats-updated true)
})

(defun standalone-thread ()
    (loopwhile t {
        (var want (standalone-should-run))

        (if (not-eq want standalone-active) {
            (def stats-kmh 0) ; The unit of the speed changes
            (setq standalone-active want)
            (setq view-force-static true)
            (setq view-force-pages true)
            (print (if want
                "dash_esc not seen, reading CAN status frames directly"
                "dash_esc present"))
        })

        (if standalone-active {
            (setq standalone-esc-id (standalone-pick-esc))
            (if (and (>= standalone-esc-id 0) (< (can-msg-age standalone-esc-id 1) 2.0))
                (standalone-sample standalone-esc-id))
        } (setq standalone-esc-id -1))

        (sleep 0.1)
    }))

@const-end
