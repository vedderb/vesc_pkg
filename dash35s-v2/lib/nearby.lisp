; Broadcasts the position with ESP-NOW and keeps the positions of others that do the same.
; A packet has 12 bytes: the letters VN, a version, a free byte, and the latitude and longitude as 32-bit numbers
; in 1e-7 degrees. Newer versions of this package can add bytes at the end and keep version 1.
; All of them use WiFi channel 1, which the display is on unless it is connected to the WiFi of a router.

(def nearby-people nil) ; (mac position seen heading-origin heading). Only nearby-rx changes it.
(def nearby-on nil)

@const-start

(def nearby-broadcast '(255 255 255 255 255 255))
(def nearby-max 16)
(def nearby-max-age 10.0)

(defun nearby-packet (position) {
    (var packet (bufcreate 12))
    (bufset-u16 packet 0 0x564E)
    (bufset-u8 packet 2 1)
    (bufset-i32 packet 4 (to-i32 (* (first position) 1.0e7f64)))
    (bufset-i32 packet 8 (to-i32 (* (second position) 1.0e7f64)))
    packet
})

; Anyone can send anything here, so the data is only read as numbers and never evaluated
(defun nearby-rx (mac data)
    (if (and settings-nearby (>= (buflen data) 12)
        (= (bufget-u16 data 0) 0x564E) (= (bufget-u8 data 2) 1)) {
        (var position (list (* (bufget-i32 data 4) 1.0e-7f64) (* (bufget-i32 data 8) 1.0e-7f64)))
        (if (and (<= (abs (first position)) 85.0) (<= (abs (second position)) 180.0)) {
            (var old (first (filter (fn (p) (eq (first p) mac)) nearby-people)))
            (var origin (if old (ix old 3) position))
            (var heading (ix old 4))
            (var (distance course) (travel origin position))
            (if (> distance 8.0) {
                (setq origin position)
                (setq heading course)
            })
            (var others (filter (fn (p) (and (not-eq (first p) mac)
                (< (secs-since (ix p 2)) nearby-max-age))) nearby-people))
            (setq nearby-people (cons (list mac position (systime) origin heading)
                (take others (- nearby-max 1))))
        })
    }))

(defun nearby-active ()
    (if settings-nearby
        (filter (fn (p) (< (secs-since (ix p 2)) nearby-max-age)) nearby-people)))

(defun nearby-thread ()
    (loopwhile t {
        (if (not-eq settings-nearby nearby-on) {
            (if settings-nearby {
                (esp-now-start)
                (esp-now-add-peer nearby-broadcast)
            })
            ; ESP-NOW can not be stopped, so the radio stays on until the display is restarted
            (event-enable 'event-esp-now-rx (if settings-nearby 1 0))
            (setq nearby-on settings-nearby)
        })
        (var position (if settings-nearby (gnss-position 2.0)))
        (if position (esp-now-send nearby-broadcast (nearby-packet position)))
        (sleep 1.0)
    }))

@const-end
