# ESP LED Strip

Segmented addressable-LED strip engine for the VESC Express as a native library, with a QML test page. LispBM sets high-level segment / effect state, and a background render thread animates, applies brightness and RGBW auto-white, and pushes pixels through the firmware rgbled driver.

Works on all Express targets (ESP32, ESP32-C3, C6, S3, S31, P4) - the package contains one binary per chip and picks the right one at runtime with `(sysinfo 'hw-target)`.

## Test UI

The package includes a VESC Tool page for testing. Each LED strip is a tab: use **+ Add** to add a strip, set its pin / LED count / type / timing, then play with effects, palettes, colour, the per-effect value and RGBW auto-white (enabled only on strips with a white channel). Several strips on different pins run at once. A **Global** tab holds master brightness and fade, an **About** button with the version and this README, plus **Sync animations** (lines up the effects on every strip, which otherwise start whenever they were set) and **Stop all**. The controls send LispBM expressions to the device as custom app data, which `esp_led_strip.lisp` evaluates. The page opens with no strips, leaving the device running whatever it already had until a strip is added.

## Extensions

| Extension | Args | Notes |
|---|---|---|
| `ext-esp_led-seg-def` | `(i pin type len [offset] [timing])` | define segment `i` (type: 0 GRB, 1 RGB, 2 GRBW, 3 RGBW, 4 WRGB - white first, e.g. WS2814. Types 2+ are 4 bytes per pixel). Segments on the same pin form one chained strip; `offset` is the segment's pixel position in the chain. `timing` selects the wire timing: 0 generic (default), 1 WS2812B, 2 WS2815, 3 SK6812, 4 SK6815. A new segment starts at brightness 0, so it stays dark until you set one - the render thread starts at `ext-esp_led-init`, and anything else would light the strip at full brightness until your first appearance update lands |
| `ext-esp_led-init` | `(n)` | start rendering the first `n` segments |
| `ext-esp_led-deinit` | `()` | blank the strips, stop rendering and release the LED driver. The blank matters because the pixels latch: releasing a pin on its own would leave them lit on their last frame |
| `ext-esp_led-seg-look` | `(i fx pal color spd bri [cycle-ms])` | full appearance in one call. `cycle-ms` is applied before the effect, so a segment joining a set lines up on the same call that changes it; omit it to leave whatever `ext-esp_led-seg-cycle` last set |
| `ext-esp_led-seg-fx` / `ext-esp_led-fx` | `(i fx)` / `(fx)` | effect per segment / all segments |
| `ext-esp_led-seg-pal` / `ext-esp_led-pal` | `(i pal)` / `(pal)` | palette: 0 = custom (set with `ext-esp_led-seg-palette`), 1..18 = built-in |
| `ext-esp_led-seg-col` / `ext-esp_led-col` | `(i color)` / `(color)` | packed `0xWWRRGGBB` |
| `ext-esp_led-col-rgb` / `ext-esp_led-col-rgbw` | `(r g b [w])` | solid color on all segments |
| `ext-esp_led-seg-bri` | `(i bri)` | per-segment brightness 0..255 |
| `ext-esp_led-seg-spd` | `(i spd)` | animation speed 0..255 |
| `ext-esp_led-seg-size` | `(i size)` | chase head / comet tail length |
| `ext-esp_led-seg-cycle` / `ext-esp_led-cycle` | `(i ms)` / `(ms)` | pin one cycle of the effect to a wall-clock time instead of driving it with `spd`. 0 (the default) hands the segment back to `spd`. Use it when strips of different lengths have to animate together: `spd` holds pixel velocity, so a travelling effect crosses a long strip more slowly and the two beat against each other, while one cycle time makes them start and finish together — at the cost of the longer strip's dot moving faster. Segments sharing a cycle time are one animation: one of them changing effect rejoins the others at their point in the cycle rather than restarting them. Reset by `ext-esp_led-seg-def` |
| `ext-esp_led-seg-fx-val` | `(i v)` | the selected effect's parameter: gauge fill 0..255, or the turn-signal mode on effect 17. Named for the slot rather than either meaning, since a magnitude and a mode selector share it; effects with no parameter ignore it |
| `ext-esp_led-seg-overlay-def` | `(i idx...)` | define up to 8 fixed overlay pixel positions (e.g. embedded highbeam LEDs) before init; effect pixels flow around them. No indices clears the overlay |
| `ext-esp_led-seg-overlay` | `(i color bri)` | overlay color and brightness at runtime (bri 0 = off) |
| `ext-esp_led-seg-on` | `(i on)` | enable/disable a segment |
| `ext-esp_led-seg-reverse` | `(i rev)` | reverse pixel order |
| `ext-esp_led-seg-color-fade` | `(i rate)` | ease this segment's colour toward a change instead of switching it, same units as `ext-esp_led-fade` (32nds of the remaining gap per 33 ms, clamped 0..32). 0 is instant and is the default, so a segment behaves as it always did until it opts in. Per segment rather than global because some colours are information rather than decoration - an alarm that fades in reads as a slow alarm. A colour of 0 means "take it from the palette", so a fade only happens between two real colours; with either end at 0 the target lands at once, which also avoids fading up from black when a segment switches from a palette effect to a solid one. Reset by `ext-esp_led-seg-def` |
| `ext-esp_led-sync` / `ext-esp_led-seg-sync` | `()` / `(i)` | restart animations from phase 0: every segment (all in the same frame, so segments running the same speed line up) or one segment. Changes nothing else about the segments |
| `ext-esp_led-seg-auto-white` | `(i en)` | derive W from the common RGB part on segment `i`. Only affects 4-colour strips, and only pixels whose white byte is 0, so an explicitly set W always wins. Off by default, and reset by `ext-esp_led-seg-def` |
| `ext-esp_led-seg-custom` | `(i)` | put segment `i` in custom mode (effect 1): a blank consumer-driven pixel buffer, so you can run your own effect while still getting brightness and the shared transmit path |
| `ext-esp_led-seg-pixel` | `(i idx color)` | set one custom pixel (packed `0xWWRRGGBB`); enters custom mode automatically |
| `ext-esp_led-seg-pixels` | `(i start colors)` | set consecutive custom pixels from `start`, `colors` a list of packed values; enters custom mode automatically |
| `ext-esp_led-seg-palette` | `(i c0 c1 c2 c3)` | set segment `i`'s custom palette (4 anchor colours) and select it (palette 0), to recolour the gradient effects |
| `ext-esp_led-bri` | `(b)` | master brightness 0..255 |
| `ext-esp_led-fade` | `(rate)` | brightness easing, master and per segment: fraction of the remaining gap closed per 33 ms in 32nds (0 = instant, default 15 = ~47%/33 ms). Colour easing is separate and per segment - see `ext-esp_led-seg-color-fade` |
| `ext-esp_led-refresh` | `(ms)` | retransmit unchanged frames after this interval, default 2000 ms; range 0..60000, with 0 transmitting every rendered frame. Changed frames still transmit immediately. Actual intervals are rounded up to a rendered frame |
| `ext-esp_led-fps` | `(n)` | target frame rate, default 30. Clamped to 5..200. Purely a smoothness / CPU trade: animation and fade speeds are held in real time, so they do not change with it |

Effects: 0 off (all pixels dark, whatever the colour), 1 custom (consumer-supplied pixels via `ext-esp_led-seg-pixel` / `-pixels`), 2 solid, 3 breathe, 4 chase, 5 rainbow, 6 sparkle, 7 comet, 8 gauge (fill by `fx-val`, pulses when `spd` > 0), 9 strobe, 10 larson/knight-rider, 11 felony (halves alternate red/blue), 12 theater (marching marquee), 13 wipe (fill then wipe to black), 14 waves (overlapping slow waves), 15 candle (warm flicker), 16 heartbeat (double pulse), 17 turn signal (splits the strip at its centre; `fx-val` selects the mode - 0 off, then left/right/hazard x solid/blink/sweep as `1 + side*3 + style`; defaults to amber when no colour is set). Each side is `(len + 1) / 2` pixels, so on an odd LED count the centre pixel belongs to both sides - that keeps the two halves the same length, which is what makes hazard sweep symmetric and stay in step.

Color semantics: a segment color of 0 means "take color from the palette" - solid, breathe, chase, sparkle, comet, strobe, larson, theater, wipe, waves and heartbeat then cycle their color through the palette, and rainbow always draws the palette. Exceptions: gauge draws the palette as a gradient along the fill for palettes 1+ (and a battery-style red-to-green gradient for palette 0), felony has fixed red/blue, and candle with color 0 uses a fixed warm flame color.

To blank a segment use effect 0 (off) or `ext-esp_led-seg-on i 0`; a color of 0 no longer does it, since every effect that takes a color now falls back to the palette. `ext-esp_led-seg-def` leaves a segment on effect 0 for the same reason, so strips stay dark between `ext-esp_led-init` and the consumer setting them up.
Palettes: 0 custom (4 anchor colours set with `ext-esp_led-seg-palette`; recolours the gradient effects - gauge excepted, which reads palette 0 as its battery gradient), 1 spectrum, 2 fire, 3 ocean, 4 neon, 5 ember, 6 traffic, 7 b&w flash, 8 police-blue, 9 sunset, 10 lava, 11 aurora, 12 forest, 13 party, 14 ice, 15 halloween, 16 christmas, 17 pastel, 18 sakura.

## Using the library

A native lib only runs on the chip it was built for, so there is one binary per
chip and the consumer picks the right one at runtime. Whichever way you get at
the binaries, the selection and the calls are the same - only the four `import`
lines differ. Pick the style that matches where your code lives:

| Your code is | Use |
| --- | --- |
| A package in the released archive | `pkg::` with `://vesc_packages/…` |
| A package built locally against a checkout | `pkg::` with a relative `.vescpkg` path |
| A sibling package in this repo | relative paths straight to the files |
| An ad-hoc script in the lisp editor | `pkg::` with `://vesc_packages/…`, or absolute paths |

### Loading the binary

```clj
; --- from the package archive (released) --------------------------------
(import "pkg::lib-esp32@://vesc_packages/lib_esp_led_strip/esp_led_strip.vescpkg" 'led-esp32)
(import "pkg::lib-esp32c3@://vesc_packages/lib_esp_led_strip/esp_led_strip.vescpkg" 'led-c3)
(import "pkg::lib-esp32c6@://vesc_packages/lib_esp_led_strip/esp_led_strip.vescpkg" 'led-c6)
(import "pkg::lib-esp32s3@://vesc_packages/lib_esp_led_strip/esp_led_strip.vescpkg" 'led-s3)
(import "pkg::lib-esp32s31@://vesc_packages/lib_esp_led_strip/esp_led_strip.vescpkg" 'led-s31)
(import "pkg::lib-esp32p4@://vesc_packages/lib_esp_led_strip/esp_led_strip.vescpkg" 'led-p4)

; --- from a locally built .vescpkg --------------------------------------
; Same labels, but the @ points at the package on disk. Build it first with
; `make -C ../lib_esp_led_strip`.
;
; (import "pkg::lib-esp32@../lib_esp_led_strip/esp_led_strip.vescpkg" 'led-esp32)
; (import "pkg::lib-esp32c3@../lib_esp_led_strip/esp_led_strip.vescpkg" 'led-c3)
; (import "pkg::lib-esp32c6@../lib_esp_led_strip/esp_led_strip.vescpkg" 'led-c6)
; (import "pkg::lib-esp32s3@../lib_esp_led_strip/esp_led_strip.vescpkg" 'led-s3)
; (import "pkg::lib-esp32s31@../lib_esp_led_strip/esp_led_strip.vescpkg" 'led-s31)
; (import "pkg::lib-esp32p4@../lib_esp_led_strip/esp_led_strip.vescpkg" 'led-p4)

; --- straight from the built files (sibling package in this repo) -------
; No packaging step and no labels - just the .bin files themselves. Build
; them first with `make -C ../lib_esp_led_strip libs`.
;
; (import "../lib_esp_led_strip/esp_led_strip/esp_led_strip_esp32.bin" 'led-esp32)
; (import "../lib_esp_led_strip/esp_led_strip/esp_led_strip_esp32c3.bin" 'led-c3)
; (import "../lib_esp_led_strip/esp_led_strip/esp_led_strip_esp32c6.bin" 'led-c6)
; (import "../lib_esp_led_strip/esp_led_strip/esp_led_strip_esp32s3.bin" 'led-s3)
; (import "../lib_esp_led_strip/esp_led_strip/esp_led_strip_esp32s31.bin" 'led-s31)
; (import "../lib_esp_led_strip/esp_led_strip/esp_led_strip_esp32p4.bin" 'led-p4)

(def target (sysinfo 'hw-target))

(def lib (cond
    ((= (str-cmp target "esp32") 0) led-esp32)
    ((= (str-cmp target "esp32c3") 0) led-c3)
    ((= (str-cmp target "esp32c6") 0) led-c6)
    ((= (str-cmp target "esp32s3") 0) led-s3)
    ((= (str-cmp target "esp32s31") 0) led-s31)
    ((= (str-cmp target "esp32p4") 0) led-p4)
    (t nil)
))

(if (eq lib nil)
    (print (str-merge "esp_led: no native lib for target " target))
    (load-native-lib lib)
)
```

All three are resolved when the consumer package is built and the data copied
into it, so the finished `.vescpkg` is self-contained either way. Only what has
to exist at build time differs: the archive, a built `.vescpkg`, or the `.bin`
files.

Relative paths resolve against the directory of the lisp file being packaged.
For an ad-hoc script that has never been saved there is no such directory, so
use the `://vesc_packages/` form or absolute paths.

### The effect and palette constants

`esp_led_defs.lisp` gives the ids readable names (`FX-RAINBOW`, `PAL-NEON`, …)
and is generated from `code.c`, so it cannot drift from the firmware. It is a
plain lisp file, imported and evaluated rather than loaded as a lib:

```clj
(import "../lib_esp_led_strip/esp_led_defs.lisp" 'esp-led-defs)
(read-eval-program esp-led-defs)

(ext-esp_led-seg-fx 0 FX-RAINBOW)
```

Generated by `make defs` (and `libs`), not in git, and **not reachable through
`pkg::`** - the library's lisp imports only the four binaries, so there is no
label for the defs. Consumers outside this repo use the numeric ids from the
tables above, or copy the file.

### The library version

`esp_led_version.lisp` is generated the same way, from the `version` file, and
defines `esp_led-version` as a `(major minor patch)` list:

```clj
(import "../lib_esp_led_strip/esp_led_version.lisp" 'esp-led-version-gen)
(read-eval-program esp-led-version-gen)

(print (str-merge "esp_led " (to-str esp_led-version)))
```

Worth importing next to the defs: a consumer embeds the `.bin` files by path, so
nothing else says which build it carries, and a stale copy misbehaves subtly
rather than failing. Generated by `make defs` (and `libs`); not in git.

### What does not come across

Only the files you import cross over. The library's own `esp_led_strip.lisp`
does not run in a consumer package, so its `esp_led-setup` helper and its
`event-data-rx` handler are not available - a package driving this lib from a
QML page has to provide its own command handling.

### Example

```clj
(ext-esp_led-seg-def 0 20 0 30) ; seg 0: pin 20, GRB, 30 px
(ext-esp_led-init 1)
(ext-esp_led-bri 128)
(ext-esp_led-seg-fx 0 5)        ; rainbow - see the effect ids above
```

Segments can sit on different pins: the firmware drives every strip from a single RMT TX channel, re-routed to the target pin on each update, so any number of pins works - the strips latch and hold their last frame between updates. The cost is that transmissions serialise, so a frame's wire time is the sum over every pin group that changed (roughly 30 us per pixel), which is what a high `ext-esp_led-fps` runs into first. At most 8 distinct pins are tracked at once, shared with anything else using `rgbled-init`; `ext-esp_led-init` errors if a pin cannot be claimed. The default timing preset covers WS2812B / WS2815 / SK6812 / SK6815; pick a specific one per pin with the `timing` argument of `ext-esp_led-seg-def`.

Frames are only transmitted when they differ from what the strip already shows (WLED-style dirty tracking), so static content keeps the data line quiet - useful on setups prone to EMF pickup. A keepalive retransmit every ~2 s heals pixels corrupted by line noise.

The render loop targets 30 fps and holds that cadence by sleeping the frame time minus the work it just did. Animation, fade and keepalive timing all advance by measured elapsed time, so `ext-esp_led-fps` is purely a smoothness / CPU trade - retuning it does not change how fast anything runs. A late frame is caught up rather than dropped, capped at 250 ms so a long stall resumes the animation instead of teleporting it.

## Quirks and limitations

- The library draws whatever the strips ask for: there is no current limiting, so sizing the supply (and capping brightness where it matters) is the consumer's job.
- Overlay pixels deliberately bypass master brightness and fading - they are meant for headlights that must not dim with the effects. Turning a segment off (`ext-esp_led-seg-on i 0`) blanks its overlay pixels too.
- The effect phase is a 32-bit accumulator advanced by elapsed time; at maximum speed it wraps about once a week, causing a single one-frame jump in the animation.
- A very high `ext-esp_led-fps` does not guarantee that rate: the loop paces itself against the work it actually did, so long chains (transmission runs at roughly 30 us per pixel) and busy setups simply settle at whatever they can sustain. Animation speed is unaffected either way.
- `ext-esp_led-sync` lines animations up only at the moment it is called. Segments then keep their own phase, so any difference in speed makes them drift apart again, and the position-based effects (chase, comet, larson, wipe, theater, turn sweep) still look different on strips of different lengths because their period follows the LED count. `ext-esp_led-seg-cycle` is the durable answer to both: a shared cycle time makes the period length-independent and keeps the segments in step on their own.
- The C interface has no way to destroy a mutex, so each load/unload cycle of the lib leaks one FreeRTOS mutex (~80 bytes of kernel heap). This only matters if LispBM is restarted very many times without a reboot.
- Segments on one pin must not overlap on the chain (validated at `ext-esp_led-init`), and must share the same color depth (3 vs 4 bytes per pixel) and timing preset.

## Building

```sh
make
```

The version lives in the `version` file (`MAJOR.MINOR.PATCH`) and nowhere else.
Bump it there and the build stamps it into `esp_led_version.lisp`, into the
Build Info the Makefile appends to `README-gen.md`, and into the About dialog.

Four files here are generated and not in git - edit the source, not the output:
`ui.qml` from **`ui.qml.in`**, `esp_led_defs.lisp` from `code.c`,
`esp_led_version.lisp` from `version`, and `README-gen.md` from **this file**.
That last one is why this README is plain GitHub-flavoured markdown while VESC
Tool renders a dialect with neither GFM tables nor an escape for `_`:
`gen_readme.py` translates between them, so write normal GFM here and see its
docstring for what it fixes.

Needs the `riscv32-esp-elf`, `xtensa-esp32-elf` and `xtensa-esp32s3-elf` toolchains, the `c_libs/RVfplib` submodule and `vesc_tool`.

## Requirements

Firmware with native lib support including `(sysinfo 'hw-target)` and the `rgbled_*` C interface. On the ESP32-S3 the firmware must be built with `CONFIG_ESP_SYSTEM_MEMPROT_FEATURE=n`.
