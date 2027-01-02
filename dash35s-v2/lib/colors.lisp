(def color-bg 0x000000)
(def color-text 0xFFFFFF)
(def color-theme 1)
(def theme-names '("White" "Black"))
(def accent-index 0)
(def accent-names '("Blue" "Teal" "Amber" "Violet"))
(def accent-light '(0x00459D 0x005B50 0x823B00 0x57239B))
(def accent-dark '(0x72CEFF 0x54F2D2 0xFFDC76 0xD6B6FF))
(def color-accent 0x72CEFF)
(def color-surface 0x111111)
(def color-track 0x292929)
(def color-border 0x454545)
(def color-regen 0x43DDB5)
(def color-drive 0xFF742E)
(def color-battery-low 0xFF6055)
(def color-battery-mid 0xFFD34D)
(def color-battery-high 0x62DB74)
(def colors-muted-aa nil)
(def colors-accent-aa nil)
(def energy-palettes nil)
(def colors-shadow-aa '(0 0x151515 0x090909 0x090909))
(def colors-map nil)
(def color-person 0xFF5CC8)

(def colors-on-accent nil)
(def colors-charging nil)
(def colors-vesc nil)
(def colors-red-icon nil)
(def colors-green-icon nil)
(def colors-blue-icon nil)
(def colors-hidden nil)
(def colors-dim-icon nil)
(def colors-white-icon nil)
(def colors-text-aa nil)
(def colors-warn nil)
(def colors-crit nil)
(def colors-ok nil)

@const-start

(defun colors-make-aa (color1 color2 num) {
    (var colors (range num))
    (looprange i 0 num
        (setix colors i (color-mix color1 color2 (/ (to-float i) (- num 1)))))
    colors
})

(defun battery-soc-percent () (to-i (clamp (round (* stats-battery-soc 100.0)) 0 100)))

(defun battery-soc-color (percent)
    (if (<= percent 48)
        (color-mix color-battery-low color-battery-mid (map-range-01 percent 18 48))
        (color-mix color-battery-mid color-battery-high (map-range-01 percent 48 82))))

(defun battery-soc-palette (percent)
    (if (= color-theme 0)
        (cond ((< percent 20) colors-crit) ((< percent 50) colors-warn) (t colors-ok))
        (colors-make-aa color-bg (battery-soc-color percent) 4)))

(defun colors-build () {
    (var light (= color-theme 0))
    (setq color-bg (if light 0xFFFFFF 0x000000))
    (setq color-text (if light 0x090E15 0xFFFFFF))
    (setq color-accent (ix (if light accent-light accent-dark) accent-index))
    (setq color-surface (if light 0xE9EEF4 0x191D23))
    (setq color-track (if light 0xCCD4DF 0x2E333C))
    (setq color-border (if light 0x7B8795 0x666E79))
    (setq color-drive (if light 0x863900 0xFFDA85))
    (setq color-regen (if light 0x006147 0x5FF5BD))

    (setq colors-text-aa (colors-make-aa color-bg color-text 4))
    (setq colors-muted-aa (colors-make-aa color-bg (if light 0x334155 0xD8E0EA) 4))
    (setq colors-accent-aa (colors-make-aa color-bg color-accent 4))
    (setq colors-on-accent (colors-make-aa color-accent color-bg 4))
    (setq colors-shadow-aa (if light '(0 0xE2E8EF 0xFFFFFF 0xFFFFFF) '(0 0x151515 0x090909 0x090909)))
    (setq energy-palettes (list
        (colors-make-aa color-bg color-drive 4)
        (colors-make-aa color-bg color-regen 4)))
    (setq color-person (if light 0xB0127F 0xFF5CC8))
    (setq colors-map (list
        (color-mix color-bg color-accent 0.06)
        (color-mix color-bg color-accent 0.15)
        (if light 0xE3B25C 0x9A753C) ; Large road, not the accent as blue looks like water
        (color-mix color-bg color-text 0.30) ; Small road
        (color-mix color-bg color-text 0.17) ; Motorway
        (if light 0x12903F 0x5FE07A) ; Cycle path
        (color-mix color-bg color-text 0.50) ; Footpath
        (if light 0x8A5A20 0xA88455) ; Track
        (if light 0xC02020 0xFF6055) ; Stairs
        (if light 0xA9CFE8 0x12405F))) ; Water

    (setq colors-ok (colors-make-aa color-bg (if light 0x00602F 0x65F699) 4))
    (setq colors-warn (colors-make-aa color-bg (if light 0x823B00 0xFFE159) 4))
    (setq colors-crit (colors-make-aa color-bg (if light 0xAB0022 0xFF727A) 4))
    (setq colors-charging (list color-bg (ix colors-ok 3) color-accent color-text))

    (setq colors-vesc (colors-make-aa color-bg (if light 0xBE3B0E 0xFF703E) 4))
    (setq colors-red-icon colors-crit)
    (setq colors-green-icon colors-ok)
    (setq colors-blue-icon (colors-make-aa color-bg (if light 0x00459D 0x72CEFF) 4))
    (setq colors-hidden (colors-make-aa color-bg color-bg 4))
    (setq colors-dim-icon (colors-make-aa color-bg (if light 0xA7AFBA 0x545B65) 4))
    (setq colors-white-icon colors-text-aa)
})

(if (eq (car (trap (colors-build))) 'exit-error)
    (print "colors-build failed"))

@const-end
