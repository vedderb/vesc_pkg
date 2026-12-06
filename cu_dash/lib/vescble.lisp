;! Controller over Bluetooth.
; ===========================================================================
; VESC over BLE
;
; Connects the display directly to a controller's Bluetooth UART, so a bike
; with BLE already on the VESC needs no second board at all - no Express, no
; ESP-NOW. Telemetry only: lights, IO outputs and a BLE BMS still need the
; link package.
;
; Requires the display firmware built with the BLE central patch (ble_cli).
; Without it these calls are undefined, the reader reports as unavailable and
; the ESP-NOW path carries on as before.
;
; The controller exposes a Nordic UART Service:
;   service 6E400001-B5A3-F393-E0A9-E50E24DCCA9E
;   write   6E400002-...   host -> VESC
;   notify  6E400003-...   VESC -> host
;
; Packets are the standard VESC framing:
;   short  [2][len][payload][crc hi][crc lo][3]
;   long   [3][len hi][len lo][payload][crc hi][crc lo][3]
; with CRC-16/CCITT, polynomial 0x1021, initial value 0.
; ===========================================================================

; In flash like the rest of the program: in the heap this took a third of it.
@const-start
(def cfg-vb-en false)          ; read a VESC over BLE rather than the link
(def cfg-vb-mac "")
(def vb-h-write -1)
(def vb-h-notify -1)
(def vb-buf nil)
(def vb-len 0)
(def vb-poll-pending false)
(def vb-poll-t 0)
(def vb-poll-retries 0)
(def vb-frames 0)
; Resyncs: a chunk that did not start where a packet should. Zero of these is
; what says the poll loop is draining long enough; without the count there is
; no way to tell a faster drain from a lossy one.
(def vb-resync 0)
; packets that framed up but failed their CRC
(def vb-bad-crc 0)
(def vb-tmp nil)
(def vb-rx-ts 0)
(def vb-last 0)
(def vb-state "off")
(def vb-dump false)
; true once the thread exists; vb-thread is the same thing and this is
; kept only because the settings page reads it
(def vb-running false)

; COMM_GET_VALUES_SETUP. Worth using over COMM_GET_VALUES because it returns
; speed in m/s, battery level and distance already computed, rather than a
; motor rpm that would need pole count and gearing to interpret.
(def vb-cmd 47)
(def vb-poll-hz 10.0)

; A controller reached through a VESC Express - the Express on BLE, the
; controller behind it on CAN, as on a Ubox with an Express fitted. The
; Express answers its own commands and silently drops the rest (its command
; switch ends in default: break), so a telemetry request sent to it plainly
; gets nothing back. VESC Tool reaches the controller with COMM_FORWARD_CAN
; (34) and the controller's CAN id; the reply comes back unwrapped. Found by
; asking the Express who is on its bus (COMM_PING_CAN, 62) when a new link
; stays silent - see vb-silent - and kept for the next link to the same
; address.
(def vb-fwd -1)         ; CAN id asked through the Express, -1 asking directly
(def vb-can-ids nil)    ; ids the Express reported that are still to try
(def vb-pinged false)
(def vb-try-t 0)        ; when the current way of asking started

; Let go of the controller link - only if there is one. Disconnecting an
; empty link 0 used to close whichever link had last been given the same
; connection number, which was usually the battery on link 1: the controller
; search does this before every attempt, so while a controller was switched
; off the battery was cut every eight seconds. Fixed in the firmware too
; (e9); this keeps boards on older firmware out of it.
; When this dash last let go of a live link, for the rest before the next
; try (see the Vesc thread). nil until the first, so a power up never waits.
(def vb-drop-t nil)
(def vb-rest-w 5.0)
; Rest after a link is lost. It was 15 s, for a module that took a connection
; made 1 to 3 s after a drop and then sent nothing. Bench, 2026-12-02, 12 drops
; at each of 4, 5, 6, 8 and 15 s: all came back, none silent, data after 11 s at
; 6 and 20 s at 15. A link that does come up silent puts it back to 15.
(def vb-lost-w 6.0)
(defun vb-drop () {
    (def vb-poll-pending false)
    (if (> (car (cdr (trap (ble-state)))) 1) {
            (trap (ble-disconnect))
            (def vb-drop-t (systime))
    })
})

(defun vb-send (payload) (if (< vb-fwd 0) (vb-send-raw payload) {
        (var n (buflen payload))
        (var w (bufcreate (+ n 2)))
        (bufset-u8 w 0 34)
        (bufset-u8 w 1 vb-fwd)
        (bufcpy w 2 payload 0 n)
        (var ok (vb-send-raw w))
        (free w)
        ok
}))

(defun vb-send-raw (payload) {
        (var n (buflen payload))
        (var head (if (<= n 255) 2 3))
        (var b (bufcreate (+ n head 3)))
        (bufset-u8 b 0 head)
        (if (= head 2) (bufset-u8 b 1 n) (bufset-u16 b 1 n))
        (bufcpy b head payload 0 n)
        ; the firmware's own crc16 - the same CRC the controller checks, in C
        ; rather than eight Lisp shifts per byte
        (bufset-u16 b (+ n head) (crc16 payload n))
        (bufset-u8 b (+ n head 2) 3)
        ; Fragment it. A GATT write carries MTU-3 bytes and this link
        ; negotiates the default 23, so twenty - and the whole packet used to
        ; go to ble-write in one call, which reports success whatever the
        ; stack then does with it. Telemetry requests are seven bytes framed
        ; and always fitted, so the link looked healthy while every packet
        ; longer than twenty bytes vanished: a mode change is forty two, and
        ; not one of them ever reached the controller. Measured on a clamped
        ; motor - a 25 km/h mode limit let it run to 31.9 km/h, while the
        ; identical frame sent over USB capped it at 10.9.
        ;
        ; Atomic, because two threads send: the mode heartbeat and the
        ; telemetry poll. The controller reassembles one byte stream, so a
        ; heartbeat slipped between two fragments of a longer packet would
        ; corrupt both.
        (var total (+ n head 3))
        (var off 0)
        (var ok true)
(if (<= total 20) {
; A complete frame needs one write, even inside the QML editor lock.
(var r (trap (ble-write vb-h-write b)))
(setq ok (and (eq (car r) 'exit-ok) (eq (ix r 1) t)))
} {
        (atomic
            (loopwhile (and ok (< off total)) {
                    (var len (if (> (- total off) 20) 20 (- total off)))
                    (var part (bufcreate len))
                    (bufcpy part 0 b off len)
                    (var r (trap (ble-write vb-h-write part)))
                    (free part)
                    (if (not (and (eq (car r) 'exit-ok) (eq (ix r 1) t))) (setq ok false))
                    (setq off (+ off len))
            }))
        })
(free b)
        ok
})

; Bluetooth gone does not mean the controller is: a link may be bringing its
; data. Clearing it outright blinked a link-only screen offline once a second
; (bench, 2026-10-23: 9 "offline" samples a minute while link frames were never
; more than 0.32 s apart) - until poll put it back.
(defun link-data-live () (< (secs-since link-on-t) 2.0))

(defun vb-poll () (if (or (not vb-poll-pending) (> (secs-since vb-poll-t) 0.5)) {
        (var p (bufcreate 1))
        (bufset-u8 p 0 vb-cmd)
        ; Only this read-only dashboard poll can be repeated. Forwarded
        ; settings requests still have no automatic retry.
        (if vb-poll-pending (def vb-poll-retries (+ vb-poll-retries 1)))
        (def vb-poll-t (systime))
        (def vb-poll-pending true)
        (if (not (vb-send p)) (def vb-poll-pending false))
        (free p)
}))

; signed reads, since the buffer helpers are unsigned
; bufget-i16 and bufget-i32 already sign extend. The hand rolled versions
; these replace subtracted 4294967296, which does not fit in a 32 bit integer,
; so a negative value came back as its unsigned form: a tachometer of -2 read
; as 4294967294 and turned into 4295 km of trip.
(defun vb-i16 (b i) (bufget-i16 b i))
(defun vb-i32 (b i) (bufget-i32 b i))

; COMM_GET_VALUES_SETUP reply, payload from index 1
; COMM_GET_VALUES_SETUP payload, offsets from the command byte:
;   1 temp_fet i16/10      3 temp_motor i16/10
;   5 current_motor i32/100   9 current_in i32/100
;  13 duty i16/1000       15 rpm i32
;  19 speed i32/1000 (m/s)   23 v_in i16/10
;  25 battery_level i16/1000  27 amp_hours i32/1e4
;  31 amp_hours_chg        35 watt_hours i32/1e4
;  39 watt_hours_chg      43 tachometer i32, metres at 1e3
;  47 tachometer_abs      51 position i32
;  55 fault u8            56 controller_id  57 num_vescs
;  58 battery_wh i32/1e3  62 odometer u32, metres  66 uptime_ms u32
; Status frames from the controller, arriving as custom app data in the same
; shape this dash sends them: [36][sid][payload...].
;
; Frame 25 carries the mode the controller is actually applying. Following it
; is what stops two displays disagreeing: whoever changed it last, every
; display ends up showing the same number, because none of them trusts its
; own request. A change this dash made itself is left alone briefly, so the
; mode does not flick back while the controller catches up - the same two
; seconds dash35b allows itself.
(def esc-mode-ts 0)
(def esc-suspend false)
(def esc-motor-bad false)
; When a status frame last arrived. A controller running dash_esc mirrors
; frame 25 to this link ten times a second, so hearing one is proof the
; package is there - and not hearing one for five seconds is proof it is not,
; which is the same silence dash_esc uses to decide a display has gone.
(def esc-seen 0)
(def esc-back 0)    ; when the controller was first heard after a gap
; Once dash_esc has been heard from the chosen controller it owns the limits
; for good, and the dash never falls back to writing them. Keyed only on its
; status being fresh, anything that held that status up - VESC Tool connected
; to the controller takes dash_esc's replies, since a Lisp send-data goes to
; whatever talked to the controller last - made the next mode change write the
; fallback limits into a dash_esc controller. The link had the same fault and
; turned a 60 A controller into 40 A on the bench. Choosing another
; controller (vb-use) starts again.
(def esc-ever false)
(def esc-sync false)    ; the controller has confirmed this dash's mode, see esc-status
(def esc-mode-raw -9)   ; the mode dash_esc last reported, its numbering
(defun esc-present () (or esc-ever (and (!= esc-seen 0) (< (secs-since esc-seen) 5.0))))

; dash_esc's SID 25: the mode the controller is actually applying and its
; two servicing states. Reached two ways - mirrored as custom app data over
; this link, or forwarded by a Charged Up Link over ESP-NOW (proc-frame) - so
; both land here and behave the same.
(defun esc-status (mode susp mbad) {
        ; A gap in these means the controller restarted or the link dropped,
        ; and either way what it says next is its own default, not a choice.
        (if (> (secs-since esc-seen) 3.0) { (def esc-sync false) (def esc-back (systime)) })
        (def esc-seen (systime))
        (def esc-ever true)
        (def esc-mode-raw mode)
        (def esc-suspend (= susp 1))
        (def esc-motor-bad (= mbad 1))
        ; his numbering is one ahead of this dash's
        (var m (- mode 1))
        ; Kids mode holds the controller at 1 whatever is chosen here. That is
        ; agreement too: without it a mode picked as the link dropped stayed on
        ; the screen over a controller in mode 1.
        (if (or (= m cfg-mode) (and kid-on (= m 1) (> cfg-mode 1) (< cfg-mode 4)))
            (def esc-sync true))
        ; Road mode the controller has not taken after two seconds of hearing
        ; it: a cu_esc_core package has no road mode and keeps its own (5 is
        ; refused, see its frame 201). Out to mode 1, as leaving road mode
        ; does, and saved - otherwise a restart brought back ROAD on the
        ; screen over whatever the controller was in, neutral after its own
        ; power up, and the two never agreed again (bench 2026-10-31).
        ; Not under kids mode: that holds the controller at 1 on purpose (the
        ; mode frame and the link's send-201 both cap it), which read as a
        ; refusal and threw road mode away for good.
        (if (and (= cfg-mode 4) (!= m 4) (not kid-on)
                 (> (secs-since esc-mode-ts) 2.0) (> (secs-since esc-back) 2.0)) {
                ; send-mode refuses while moving in simple mode; this frame
                ; comes round again ten times a second, so the slot is written
                ; once, when the change is made
                (if (send-mode 1) {
                        (print "road mode: not on this controller")
                        (eeprom-store-i 64 1)
                })
        })
        ; Taking the controller's mode is for a mode set somewhere else - a
        ; second display. Only once the two have agreed, then: just after a
        ; power up dash_esc reports its own default, neutral, before it has
        ; heard this dash, and adopting that left a cart that powered up in
        ; neutral (2026-10-06).
        ; Road mode is not adopted away from under kids mode either: the
        ; controller's 1 there is kids mode's, not a second display's.
        (if (and esc-sync (!= m cfg-mode)
                 (not (and kid-on (= cfg-mode 4)))
                 (> (secs-since esc-mode-ts) 2.0)
                 (>= m -1) (<= m 3)) {
                (def cfg-mode m)
                ; and what the link is told, at the same count: otherwise its
                ; repeat would keep sending the old choice and undo a mode set
                ; somewhere else (a second display)
                (def mode-state (cons m (if mode-state (cdr mode-state) 0)))
        })
})

(defun vb-frame (p) (if (< (buflen p) 2) nil {
        (setup-from-ble p) (hall-from-ble p) (pm-receive p 1 2)
        (if (and (= (bufget-u8 p 1) 25) (>= (buflen p) 6))
            (esc-status (bufget-u8 p 3) (bufget-u8 p 4) (bufget-u8 p 5)))
        ; cruise on or off, mirrored by cu_esc_base 1.0.2 and later (the CAN
        ; frame a display on the bus hears): what "any press cancels cruise"
        ; needs to know
        (if (and (= (bufget-u8 p 1) 202) (>= (buflen p) 3)) {
                (def x-cruise (bufget-u8 p 2))
                (def x-cruise-t (systime))
        })
        ; Wheelie Control's own lines, when that is what the controller runs
        (if (>= (buflen p) 4) (whl-from-ble p))
}))

(defun vb-parse (b) (if (< (buflen b) 56) nil {
        (def vb-poll-pending false)
        (if vb-dump {
                (def vb-dump false)
                (var s "VBRAW:")
                (looprange i 0 (buflen b)
                    (setq s (str-merge s (str-from-n (bufget-u8 b i) "%02X"))))
                (print s)
        })
        (def d-tesc (/ (to-float (vb-i16 b 1)) 10.0))
        (def d-tmot (/ (to-float (vb-i16 b 3)) 10.0))
        (def d-amps (/ (to-float (vb-i32 b 5)) 100.0))
        (var i-in (/ (to-float (vb-i32 b 9)) 100.0))
        (def d-duty (/ (to-float (vb-i16 b 13)) 1000.0))
        (var ms (/ (to-float (vb-i32 b 19)) 1000.0))
        (def d-speed (* ms 3.6))
        (charge-speed-sample)
        (def d-volt (/ (to-float (bufget-u16 b 23)) 10.0))
        (def d-soc (/ (to-float (bufget-u16 b 25)) 1000.0))
        (def d-wh (/ (to-float (vb-i32 b 35)) 10000.0))
        ; distance is sent as metres scaled by 1e3, so a million gives km
        (var tk (/ (to-float (vb-i32 b 43)) 1000000.0))
        (trip-in (if (< tk 0.0) 0.0 tk))
        (def d-fault (bufget-u8 b 55))
        ; the odometer is plain metres, and only in longer replies
        (if (>= (buflen b) 66)
            (def d-odo (/ (to-float (bufget-u32 b 62)) 1000.0)))
        (def d-iin i-in)
        (def d-kw (* d-volt i-in 0.001))
        ; Only a stand-in. A real pack reports its own temperature and the
        ; BMS driver writes that instead; overwriting it here at five hertz
        ; would put the controller's heatsink back on the battery readout.
        (if (not (bms-live)) (def d-tbat d-tesc))
        (def d-last (systime))
        (def d-online true)
        ; A frame arriving is the definition of connected. Without this, a
        ; quiet patch long enough to trip the two second check leaves the
        ; status reading "link lost" for the rest of the ride, while the
        ; numbers beside it update perfectly well.
        (if (not-eq vb-state "connected") (def vb-state "connected"))
        (def vb-frames (+ vb-frames 1))
        ; the first frame of this connection: the wait below counts from
        ; here, not from the connect - through an Express still looking
        ; for the controller's id, telemetry can start six seconds in
        (if (< vb-last vb-up) (def vb-first (systime)))
        (def vb-last (systime))
        (def vb-backoff 0)
        ; d-volt is known by now, so the watt limit can be worked out - but
        ; only once it is certain nothing on the far end owns the limits.
        ; Applied on the first frame, as it was, it ran before dash_esc had
        ; said a word: the fallback's mode 1 went into a dash_esc controller,
        ; dash_esc took it for the owner's own limits, and "restored" them
        ; when the display left - 20 km/h and no regen until a power cycle
        ; (cart, 2026-10-06). dash_esc speaks within a second or two, so five
        ; seconds of silence from it is a controller without it.
        (if vb-mode-pending
            (cond ((or (esc-present) (link-carries)) (def vb-mode-pending false))
                  ((> (secs-since vb-first) 5.0) {
                        (def vb-mode-pending false)
                        (trap (vb-mode-apply cfg-mode))
                  })
                  (t nil)))
        true
}))

(defun vb-dispatch (p) {
        (gw-app-reply p)
        (var c (bufget-u8 p 0))
        ; An outstanding dashboard poll can also answer an unsent host setup
        ; read. Only this identical read is shared; never a settings command.
        ; Route cancellation can release gw-job on the Gateway thread.
        ; Keep its existence check and payload access in one snapshot.
        (var shared (atomic (and (= c vb-cmd) (>= (buflen p) 56)
                         vb-poll-pending gw-ble-busy (not gw-ble-sent)
                         gw-job (= (bufget-u8 (ix gw-job 1) 0) vb-cmd))))
        (var forwarded (and (or gw-ble-sent shared) (gw-ble-reply p)))
        ; A forwarded setup response is also a fresh dashboard sample.
        (if (= c vb-cmd) (trap (vb-parse p))
        (if (not forwarded) (cond
            ; Custom app data: the dash_esc package mirroring a status frame
            ; that a display on the CAN bus would have heard directly.
            ((= c 36) (trap (vb-frame p)))
            ((= c 62) (vb-can-list p)))))
})

; The Express's answer to COMM_PING_CAN: every id that answered on its bus.
; The configured ESC id goes first if it is there.
(defun vb-can-list (p) {
        (var ids nil)
        (looprange i 1 (buflen p) (setq ids (cons (bufget-u8 p i) ids)))
        (setq ids (reverse ids))
        (def vb-can-ids (append (filter (fn (x) (= x cfg-esc-id)) ids)
                                (filter (fn (x) (!= x cfg-esc-id)) ids)))
        (if (eq vb-can-ids nil) (def vb-state "nothing on CAN"))
})

(defun vb-ping () {
        (var p (bufcreate 1))
        (bufset-u8 p 0 62)
        (vb-send-raw p)
        (free p)
})

; A link that has said nothing since it came up. Asked directly first; then
; the Express is asked who is on its bus and each id gets a turn; only when
; that runs out is it not a controller. Timed from when this way of asking
; began, not from the last frame ever - that was the bug in the first
; version, which measured from a frame on some earlier link and gave a new
; one no time at all.
(defun vb-silent () {
        (var s (secs-since vb-try-t))
        (cond
            ((< s 1.5) nil)
            ((not vb-pinged) {
                    (def vb-pinged true)
                    (def vb-fwd -1)
                    (def vb-can-ids nil)
                    (def vb-state "looking on CAN")
                    (def vb-try-t (systime))
                    (vb-ping)
            })
            ((and vb-can-ids (or (< vb-fwd 0) (> s 2.5))) {
                    (def vb-fwd (car vb-can-ids))
                    (def vb-can-ids (cdr vb-can-ids))
                    (def vb-state (str-merge "asking CAN id " (str-from-n vb-fwd "%d")))
                    (def vb-try-t (systime))
            })
            ((> s (if (>= vb-fwd 0) 2.5 5.0)) {
                    (def vb-state "no data - not a controller?")
                    (def vb-fwd -1)
                    (vb-drop)
                    (def vb-linked false)
                    (def vb-min-w 15)
                    (def vb-lost-w 15.0)
                    (vb-wait)
            })
            (t nil))
})

; Notifications arrive in MTU sized chunks cut with no regard for packet
; boundaries, so one chunk can finish one packet and start the next. That
; became routine once dash_esc began sending its status frame here at ten
; hertz between the telemetry replies - and the old version handled one
; packet per chunk and threw the rest away, so whichever packet started
; inside a chunk was lost. This walks every complete packet in the buffer,
; checks its CRC (before, only the end byte was checked) and keeps the
; unfinished tail for the next chunk. Anything that does not frame up costs
; one byte and a rescan, which is what the controller's own decoder does.
; A notification that is one whole, CRC-valid packet by itself. The
; controller's radio interleaves packets a notification at a time: dash_esc's
; status frame, which always fits in one, turns up between the third and
; fourth notifications of a telemetry reply. Appended to the partial reply, it
; failed the reply's CRC and cost the reply - eight times in two minutes on
; the bench. Taken on its own, both survive.
(defun vb-whole (c cn) {
        (var plen (- cn 5))
        (if (and (> plen 0) (= (bufget-u8 c 0) 2) (= (bufget-u8 c 1) plen)
                 (= (bufget-u8 c (- cn 1)) 3)) {
                (var p (bufcreate plen))
                (bufcpy p 0 c 2 plen)
                (var ok (= (crc16 p plen) (bufget-u16 c (+ plen 2))))
                (if ok (vb-dispatch p))
                (free p)
                ok
        } false)
})

(defun vb-feed (chunk)
    (if (and (> vb-len 0) (vb-whole chunk (buflen chunk)))
        (def vb-rx-ts (systime))
        (vb-feed-buf chunk)))

(defun vb-feed-buf (chunk) {
        (var cn (buflen chunk))
        (if (> (+ vb-len cn) 1024) (def vb-len 0))
        ; A partial packet that has sat for a quarter of a second is not
        ; going to finish - its start byte was noise. Rescan past it rather
        ; than wait for a length that is never coming.
        (var off (if (and (> vb-len 0) (> (secs-since vb-rx-ts) 0.25)) 1 0))
        (def vb-rx-ts (systime))
        (bufcpy vb-buf vb-len chunk 0 cn)
        (def vb-len (+ vb-len cn))
        (var more true)
        (loopwhile (and more (< off vb-len)) {
                (var s0 (bufget-u8 vb-buf off))
                (var hdr (if (= s0 2) 2 3))
                (var avail (- vb-len off))
                (cond
                    ((and (not-eq s0 2) (not-eq s0 3)) {
                            (def vb-resync (+ vb-resync 1))
                            (setq off (+ off 1))
                    })
                    ((< avail hdr) (setq more false))
                    (t {
                            (var plen (if (= s0 2) (bufget-u8 vb-buf (+ off 1))
                                                   (bufget-u16 vb-buf (+ off 1))))
                            ; The 75100 BLE UART wraps a 256-byte reply's
                            ; one-byte length to zero (captured on the bench).
                            ; USB uses the normal long header. Accept this
                            ; radio encoding only with the full payload, CRC
                            ; and stop byte below; long-header zero stays invalid.
                            (if (and (= s0 2) (= plen 0)) (setq plen 256))
                            (var total (+ hdr plen 3))
                            (cond
                                ((or (= plen 0) (> total 518)) {
                                        (def vb-resync (+ vb-resync 1))
                                        (setq off (+ off 1))
                                })
                                ((< avail total) (setq more false))
                                ((not-eq (bufget-u8 vb-buf (+ off total -1)) 3) {
                                        (def vb-resync (+ vb-resync 1))
                                        (setq off (+ off 1))
                                })
                                (t {
                                        (var p (bufcreate plen))
                                        (bufcpy p 0 vb-buf (+ off hdr) plen)
                                        (if (= (crc16 p plen)
                                               (bufget-u16 vb-buf (+ off hdr plen))) {
                                                (vb-dispatch p)
                                                (setq off (+ off total))
                                        } {
                                                (def vb-bad-crc (+ vb-bad-crc 1))
                                                (setq off (+ off 1))
                                        })
                                        (free p)
                                }))
                    }))
        })
        ; keep the unfinished tail; bufcpy is memcpy, so not in place
        (if (> off 0) {
                (var left (- vb-len off))
                (if (> left 0) {
                        (bufcpy vb-tmp 0 vb-buf off left)
                        (bufcpy vb-buf 0 vb-tmp 0 left)
                })
                (def vb-len left)
        })
})

; Short UUIDs come back as integers and long ones as strings, and handing an
; integer to str-find raises rather than missing. Comparing the length first
; keeps the loop quiet - trapping the error works but prints on every pass.
; Short UUIDs come back as integers and long ones as arrays. Checking the type
; up front matters: a string call on an integer throws, and trap still prints
; the error even though it swallows it, so guarding after the fact is not
; enough to keep the console clean.
(defun vb-has (u s)
    (if (eq (type-of u) type-array)
        (not-eq (str-find u s) -1)
        false))

(defun vb-find () {
        (def vb-h-write -1)
        (def vb-h-notify -1)
        (loopforeach c (ble-chars) {
                (var u (ix c 0))
                (if (vb-has u "6E400002") (def vb-h-write (ix c 1)))
                (if (vb-has u "6E400003") (def vb-h-notify (ix c 1)))
        })
        ; A device that is not a controller is retried for ever, so printing
        ; every attempt buries everything else in the console. Only the change
        ; is news.
        (var ok (and (>= vb-h-write 0) (>= vb-h-notify 0)))
        (if (not-eq ok vb-had-uart) {
                (def vb-had-uart ok)
                (print (list "uart handles: write" vb-h-write "notify" vb-h-notify))
        })
        ok
})

; The firmware takes the peer's address type from the scan cache and falls
; back to public if the address is not there. VESC modules advertise with a
; random address, so connecting without a recent scan uses the wrong type and
; the open never completes. Scan first, every time.
; An empty address must not be treated as a match: str-find returns 0 for an
; empty needle, so without this guard the first device in the scan list gets
; connected to instead.
(defun vb-seen () {
        (if (< (str-len cfg-vb-mac) 17) false {
                (var f false)
                (loopforeach d (car (cdr (trap (ble-scan-list))))
                    (if (eq (str-find (ix d 0) cfg-vb-mac) 0) (setq f true)))
                f
        })
})

; One connect at a time in the firmware: while the battery's link is still
; connecting, another ble-connect returns nil at once (since the connect wait
; left the evaluator, 2026-10-28; before, the evaluator itself was the queue).
; That nil is not the other device refusing, and counted as one it backed the
; controller off for minutes after three. So the other link's connect is
; waited out first - at most the firmware's own ten seconds.
; Separate from standalone.lisp's ble-busy picker flag. That flag is
; reassigned by scans and taps, so it must never name this function.
(defun ble-link-busy (li)
    (match (trap (ble-state li))
        ((exit-ok (? s)) (or (= s 2) (= s 3)))
        (_ false)))

; One scanner, three users: this link, the battery's (antbms.lisp) and the lists
; a person picks from. Starting a scan empties the results and stopping one
; stops it for everybody, so the battery sat out eight seconds of a scan the
; controller had ended, and either link could empty a list being made (bench,
; 2026-12-02: battery data 11 to 50 s after power-up, controller always 7).
; scan-gen counts scans ended here, so a link still looking knows to start
; another; while a list is being made (ble-hold) both links keep off.
(def scan-gen 0)
(def ble-hold false) (def ble-hold-t 0)
(defun ble-hold-on () { (def ble-hold-t (systime)) (def ble-hold true) })
(defun ble-held () (and ble-hold (< (secs-since ble-hold-t) 11.0)))
(defun ble-hold-wait () (loopwhile (ble-held) (sleep 0.3)))
(defun scan-end () (if (not (ble-held)) {
        (trap (ble-scan-stop))
        (def scan-gen (+ scan-gen 1))
}))
; Seconds since any scan heard this address; nil on firmware without the call.
(defun ble-heard (mac secs)
    (match (trap (ble-seen-ago mac))
        ((exit-ok (? a)) (and (>= a 0.0) (< a secs)))
        (_ false)))

(defun ble-wait-other (li) {
        (var n 0)
        (loopwhile (and (< n 28) (ble-link-busy li)) {
                (sleep 0.4)
                (setq n (+ n 1))
        })
})

(defun vb-link () {
        (if (< (str-len cfg-vb-mac) 17) {
                (def vb-state "no controller chosen")
                false
        } {
        ; the first look after a miss is a full one; after that, watching
        (var watch (and (or (> vb-backoff 0) (vb-phone)) (vb-gentle true)))
        (def vb-state (if watch "watching for controller" "scanning"))
        (def vb-refused false)
        (ble-hold-wait)
        (vb-drop)
        (ble-wait-other 1)   ; no scan starts under a connect
        (trap (ble-scan-start 5))
        (var gen scan-gen)
        ; Stop as soon as the wanted address turns up rather than sitting out
        ; the whole window. It matters where the display is powered from the
        ; controller's servo connector: both come up together, the controller
        ; is not advertising yet when the display first looks, and every
        ; retry that waits five and a half seconds it did not need to is five
        ; and a half seconds of somebody looking at a screen with no numbers.
        (var n 0)
        (var found false)
        (loopwhile (and (not found) (not (ble-held)) (< n (if watch 13 14))) {
                (sleep 0.4)
                (setq found (or (vb-seen) (ble-heard cfg-vb-mac 1.0)))
                ; the battery's link ended the scan: go on with one of our own
                (if (and (not found) (!= gen scan-gen)) {
                        (ble-wait-other 1)
                        (trap (ble-scan-start 5))
                        (setq gen scan-gen)
                })
                (setq n (+ n 1))
        })
        ; Scanning drops to a tenth of the time once a controller is connected,
        ; and a battery is easily missed then. So a battery still to be found
        ; gets up to 1.2 s more of this full scan.
        (if (and found (not watch)) {
                (var k 0)
                (loopwhile (and (< k 3) (ab-wanted) (not (ab-direct)) (not (ble-heard cfg-ab-mac 5.0))) {
                        (sleep 0.4)
                        (setq k (+ k 1))
                })
        })
        (scan-end)
        (if watch (vb-gentle nil))
        (sleep 0.3)
        (if (not (or (vb-seen) (and found (ble-heard cfg-vb-mac 10.0)))) {
                (def vb-state "not advertising")
                false
        } (if (vb-is-display (vb-seen-name)) {
                (def vb-state "saved device is a display")
                (def vb-wrong true)
                false
        } {
                (def vb-state "connecting")
                (ble-wait-other 1)
                (def vb-try (systime))
                (trap (ble-connect cfg-vb-mac))
                (if (not-eq (car (cdr (trap (ble-state)))) 4) {
                        (def vb-state "connect failed")
                        (def vb-refused true)
                        (def vb-fails (+ vb-fails 1))
                        (if (>= vb-fails 3) (def vb-nocon true))
                        false
                } {
                        (sleep 1.0)
                        (if (not (vb-find)) {
                                (def vb-state "not a controller")
                                (def vb-wrong true)
                                false
                        } {
                                ; register first, then the descriptor: reversed,
                                ; the stack drops notifications before the app
                                ; ever sees them
                                (trap (ble-notify vb-h-notify))
                                (sleep 0.5)
                                (trap (ble-cccd vb-h-notify))
                                (sleep 0.5)
                                (def vb-len 0)
                                (def vb-poll-pending false)
                                (def vb-linked true) (def vb-stale false)
                                (def vb-up (systime))
                                ; a CAN id found last time is asked first
                                (def vb-pinged false)
                                (def vb-try-t (systime))
                                (def vb-wrong false)
                                (def vb-nocon false)
                                (def vb-fails 0)
                                ; Mode limits are RAM only on the controller,
                                ; so a controller that has restarted - a
                                ; power cycle, a brownout, a connector
                                ; knocked loose - comes back on its flashed
                                ; config while the dash still shows the mode
                                ; the rider chose. On a speed limited cart
                                ; that means full power returning silently
                                ; behind an unchanged screen.
                                ;
                                ; Asked for here and sent on the first frame
                                ; rather than now: the mode's battery limit
                                ; becomes a watt limit, which needs the pack
                                ; voltage, and at this point nothing has been
                                ; received yet and d-volt is still zero.
                                (def vb-mode-pending true)
                                (def vb-state "connected")
                                true
                        })
                })
        }))
        })
})

; The radio keeps a connection across a restart of the program, so on the
; first pass ble-state already reads connected while nothing in here knows
; the characteristic handles or has subscribed to notifications. The thread
; would then sit at "connected" with no data arriving, for ever - which is
; what installing an update with the controller switched on looked like.
; This says whether the linking was done by this run, not by a previous one.
(def vb-linked false)
(def vb-stale false)    ; linked, gone quiet after data: drop and rest

; Backing off. A dash that cannot reach its controller - switched off, out of
; range, or the saved address is not a controller at all - used to scan and
; connect again every few seconds for ever. Every scan and every connect
; attempt takes the radio away from the display's own server, and measured
; on the bench a phone then got an answer from VESC Tool's first request two
; times in five, against five in five with the link released. So each
; failure waits longer before the next try: 5, 10, 20, 40, then every 60
; seconds, back to nothing the moment a telemetry frame arrives. The wait is
; sliced so releasing the radio or turning the link off takes effect at once.
(def vb-backoff 0)
; A phone can use the controller gateway while the screen reconnects its
; downstream controller. Older firmware retains the quiet-radio behavior.
(defun vb-phone () (eq (car (cdr (trap (connected-ble)))) t))
(defun vb-can-reconnect () (or (not (vb-phone)) gw-app-supported))

; Watching for a controller that is off. Controllers switch themselves off
; after a while with nothing happening (thirty minutes on the bench Flipsky),
; and the rider turning one back on expects the dash to find it in seconds.
; Backing off to a minute between looks made that up to 66 s. On firmware
; that can scan gently (ble-scan-gentle, 10% duty rather than 60%) the dash
; instead looks gently for five seconds with three between, about as much
; radio time as the old six-second hard scan every minute. Measured on the
; bench battery, a slow advertiser: a gentle scan found it within 5 s in 7 of
; 8 tries (median 3 s), so one look usually does. VESC Tool still connected
; 10 of 10 while the dash watched. Firmware without it keeps the old backoff.
(def vb-gentle-ok nil)

(defun vb-gentle (on) {
        (var ok (eq (car (trap (ble-scan-gentle on))) 'exit-ok))
        (if on (def vb-gentle-ok ok))
        ok
})

; A refused connect is not like a scan. ble-connect holds the whole program
; until the link is up or ten seconds have gone, so a controller that is seen
; but will not finish linking (bench Flipsky 2026-10-27: link up, service
; discovery never done, RF timeout) froze drawing, the link board's data and
; the REPL for ten seconds out of every twenty, for as long as it went on.
; After three refusals running the next try waits 1, 2, 4, then 5 minutes
; (bench, once a minute: still 13% of the time frozen); choosing a
; controller tries at once. A controller that is off is
; still watched for every few seconds - that costs no freeze.
(def vb-refused false)

; A controller module that took a connection and then sent nothing needs a
; rest before the next one. Bench Flipsky 2026-10-29: reconnected 3 s after a
; drop, its module accepted the link and the notification subscription and
; then sent nothing; retried every 3 s (the gentle watch) it stayed that way
; for minutes, and fifteen seconds without a connection cleared it.
(def vb-min-w 0)

(defun vb-wait () {
        (def vb-backoff (if (< vb-backoff 5) 5
                            (if vb-gentle-ok 3
                                (if (> (* vb-backoff 2) 60) 60 (* vb-backoff 2)))))
        (var w (if (and vb-refused (>= vb-fails 3))
                   (if (>= vb-fails 6) 300 (* 60 (shl 1 (- vb-fails 3))))
                   vb-backoff))
        (if (< w vb-min-w) (setq w vb-min-w))
        (def vb-min-w 0)
        ; choosing a controller ends the wait (vb-pick). It went by vb-fails
        ; dropping, which never happened when it was already 0 - not
        ; advertising and not a controller do not count as fails - so a new
        ; choice sat out up to a minute.
        (var p0 vb-pick)
        (var t0 (systime))
        (loopwhile (and (< (secs-since t0) w) cfg-vb-en (not vb-paused) (not (vb-held))
                        (= vb-pick p0))
            (sleep 0.5))
})

; Every CUP-3.5 display advertises the same VESC service a controller does,
; so to the scan a display looks like one. Pairing a display to a display is
; never right: it gets no telemetry, and it holds the other display's radio
; so no phone can reach that one. Seen on the bench after a flash - a dash
; paired to another display, connecting, getting nothing, dropping it and
; connecting again, for ever.
(defun vb-is-display (name)
    (and (eq (type-of name) type-array)
         (or (eq (str-find name "CUP-") 0)
             (eq name (car (cdr (trap (conf-get 'ble-name))))))))

(defun vb-seen-name () {
        (var nm nil)
        (loopforeach d (car (cdr (trap (ble-scan-list))))
            (if (eq (str-find (ix d 0) cfg-vb-mac) 0) (setq nm (ix d 1))))
        nm
})

; When the link last came up, and when a connect was last attempted.
;
; The banner is driven by telemetry rather than by link state, on purpose -
; a link to the wrong device is up and silent, and hiding the way back in at
; that moment strands somebody. But it also fires during the ordinary gap
; between a link being established and the first frame arriving, so a dash
; that is connecting says CONTROLLER OFF OR IN USE at the very moment it is
; doing the right thing. These two let the banner hold its tongue while
; something is actually in progress.
(def vb-up 0)
(def vb-first 0)   ; this connection's first telemetry frame
(def vb-try 0)

; A device that answers but carries no Nordic UART service is not a
; controller, and no amount of retrying will turn it into one. Remembered so
; the screen can say so, instead of cycling "scanning, connecting" for ever
; at somebody who tapped the wrong row of the scan list.
(def vb-wrong false)
(def vb-had-uart false)

; Set when a link is made, cleared by the first frame that acts on it.
(def vb-mode-pending false)

; A VESC BLE module takes one central at a time, so while the dash holds the
; link nobody can reach the controller with VESC Tool - not the owner, and
; not whoever is helping them over the phone. Releasing is the only way
; short of powering the screen off.
;
; Deliberately not saved. Someone who releases the link to configure the
; controller and then forgets has a dash that is working again after the
; next power cycle, rather than one that looks broken and needs a menu they
; will not find.
(def vb-paused false)

; A link board that is carrying the controller makes Bluetooth to it
; redundant: the controller usually has no BLE module, and when it does,
; holding it shuts out the owner's phone and doubles every reading. So while
; the link has answered for a few seconds Bluetooth lets go and stays off, and
; it comes back by itself once the link has been quiet for two seconds. At
; power up a paired link gets the first few seconds, so the dash does not
; connect over Bluetooth only to drop it again.
(def vb-t0 0)
(defun vb-standby () (and (link-carries) (> (secs-since link-on-t0) 3.0)
    (not (and setup-owner (= (ix setup-owner 0) 2)))))
(defun vb-grace () (and link-saved (< (secs-since vb-t0) 8.0)))
(defun vb-held () (or (vb-standby) (vb-grace)))

; Turning the source off must also release its BLE connection. Otherwise
; the UI says off while the controller's radio remains occupied.
(defun vb-off () {
        (if (= (car (cdr (trap (ble-state)))) 4) (vb-drop))
        (def vb-linked false)
        (def vb-state "off")
})

; Connecting can fail for two quite different reasons and the rider needs
; them apart: a device that refuses the connection is almost never their
; controller, while their own controller can refuse once and be fine next
; time. So count consecutive failures and only call it a bad pick after a
; few - keyed off a sticky flag rather than off vb-state, which cycles
; through connecting and scanning and would make the banner flicker.
(def vb-nocon false)
(def vb-fails 0)

(def vb-thread false)

; Drain the response for the request being serviced. A forwarded read does
; not need to wait for the next dashboard sample after its reply arrives.
; If a job arrives during a dashboard read, send it as soon as that complete
; response clears the existing pending/partial-frame gate.
(defun vb-service () {
    (var t0 (systime))
    (var got vb-frames)
    (var serving gw-ble-busy)
    (if serving (gw-ble-poll) { (vb-poll) (whl-keep) })
    (loopwhile (and (or gw-ble-busy (and (not serving) (= got vb-frames)))
                    (< (secs-since t0) 0.15)) {
        (if gw-ble-busy { (setq serving true) (gw-ble-poll) })
        (var f (car (cdr (trap (ble-rx)))))
        (if f (vb-feed f) (sleep 0.005))
    })
    ; Keep the dashboard's normal poll period, but do not rate-limit
    ; forwarded replies behind it. Return the outer worker's next yield.
    (if (not serving) {
        (var idle-s (- (/ 1.0 vb-poll-hz) (secs-since t0) 0.04))
        (if (> idle-s 0.0) (sleep idle-s))
    })
    (if serving 0.005 0.04)
})

(defun vb-start () {
        ; calling this twice would leave two threads reconnecting over each
        ; other, which looks like a connection that never settles
        (if vb-thread (print "vesc ble already running") {
        (if (not (eq (car (trap (ble-state))) 'exit-ok)) {
                (def vb-state "no ble central in firmware")
                false
        } {
                (def vb-buf (bufcreate 1024))
                (def vb-tmp (bufcreate 1024))
                (def vb-t0 (systime))

                ; The drive mode is a heartbeat, not a one-off. dash_esc puts
                ; the owner's own limits back after five seconds without a
                ; display, so a dash that said "mode 2" once and went quiet
                ; would have the vehicle quietly revert underneath the number
                ; still on its screen. Ten a second is what a CAN display
                ; sends; the frame is four bytes, so it costs nothing.
                (loopwhile-thd ("EscBeat" 120) t {
                        (match (trap (loopwhile t {
                                    ; not while a link carries the mode,
                                    ; see send-mode
                                    (if (and cfg-vb-en vb-linked (not (link-carries)))
                                        (vb-mode-frame cfg-mode))
                                    (sleep (/ 1.0 esc-beat-hz))
                        }))
                            ((exit-ok (? a)) nil) (_ (print "esc beat crashed")))
                        (sleep 1.0)
                })

                (loopwhile-thd ("Vesc" 200) t {
                        (match (trap (loopwhile t {
                                    (var next-wait 0.04)
                                    (if (and cfg-vb-en (not vb-paused) (not (vb-held))) {
                                            ; a connection this run did not
                                            ; make is no use: the handles and
                                            ; the subscription went with the
                                            ; program that made it
                                            (if (or (not vb-linked) vb-stale
                                                    (!= (car (cdr (trap (ble-state)))) 4))
                                                (if (not (vb-can-reconnect)) {
                                                        ; and straight back
                                                        ; once it lets go
                                                        (def vb-state "waiting - VESC Tool connected")
                                                        (def vb-backoff 0)
                                                        (sleep 0.5)
                                                    } {
                                                        ; A link that just went
                                                        ; away rests first: see
                                                        ; vb-min-w. Straight back
                                                        ; in, the module took it
                                                        ; and sent nothing about
                                                        ; one time in three.
                                                        ; Not vb-wait: that raises
                                                        ; the backoff, and the
                                                        ; scan after it would be
                                                        ; the gentle one.
                                                        (if vb-linked {
                                                                (def vb-linked false)
                                                                (def vb-stale false)
                                                                (def vb-state "link lost")
                                                                (def vb-drop-t (systime))
                                                                (def vb-rest-w vb-lost-w)
                                                        })
                                                        ; and five seconds after
                                                        ; letting one go on purpose
                                                        ; (released, standby, a
                                                        ; link that went quiet):
                                                        ; those came straight back
                                                        ; too. Three seconds after
                                                        ; a release was clean 98
                                                        ; times in two soaks; one
                                                        ; or two was the trouble.
                                                        ; A controller chosen
                                                        ; meanwhile (vb-use) is a
                                                        ; new one: no rest for it.
                                                        (var mac0 cfg-vb-mac)
                                                        (loopwhile (and vb-drop-t (< (secs-since vb-drop-t) vb-rest-w)
                                                                        cfg-vb-en (eq cfg-vb-mac mac0)
                                                                        (not vb-paused) (not (vb-held)))
                                                            (sleep 0.5))
                                                        (def vb-rest-w 5.0)
                                                        (if (not (vb-link)) (vb-wait))
                                                    }))
                                            (if (= (car (cdr (trap (ble-state)))) 4) {
                                                    (setq next-wait (vb-service))
                                            })
                                            ; nothing for two seconds means the
                                            ; link is gone, so let the dash show it
                                            (if (> (secs-since vb-last) 2.0) {
                                                    (def d-online (link-data-live))
                                                    (if (eq vb-state "connected")
                                                        (def vb-state "link lost"))
                                                    ; gone quiet: make the next
                                                    ; pass discover again rather
                                                    ; than trust a stale link
                                                    ; nothing on this link at all since it
                                                    ; came up: see vb-silent
                                                    ; - on a live link only: run
                                                    ; between failed tries it put
                                                    ; "not a controller?" over
                                                    ; "not advertising" and added
                                                    ; a second wait to each
                                                    (if (not vb-linked) nil
                                                    (if (< vb-last vb-up)
                                                        (vb-silent)
                                                        ; and a link that went
                                                        ; quiet after data rests
                                                        ; like a lost one: let
                                                        ; go, and the pass above
                                                        ; waits before the next
                                                        ; try (it found straight
                                                        ; back in by clearing
                                                        ; vb-linked, which skips
                                                        ; the rest)
                                                        (if (and (> (secs-since vb-last) 6.0) (not vb-stale)) {
                                                                (vb-drop)
                                                                (def vb-stale true)
                                                        })))
                                            })
                                    } {
                                            ; Released on purpose: let go of
                                            ; the radio so something else can
                                            ; have it, and keep letting go -
                                            ; the module starts advertising
                                            ; again the moment we drop it and
                                            ; a half-open link would take it
                                            ; straight back.
                                            (cond
                                                (vb-paused {
                                                    (if (= (car (cdr (trap (ble-state)))) 4)
                                                        (vb-drop))
                                                    (def vb-linked false)
                                                    (def d-online (link-data-live))
                                                    (if (not-eq vb-state "released")
                                                        (def vb-state "released"))
                                                })
                                                ; the link has the controller,
                                                ; see vb-standby; back without
                                                ; a wait when it stops
                                                (cfg-vb-en {
                                                    (if (= (car (cdr (trap (ble-state)))) 4)
                                                        (vb-drop))
                                                    (def vb-linked false)
                                                    (def vb-backoff 0)
                                                    (if (not-eq vb-state "standby - link")
                                                        (def vb-state "standby - link"))
                                                })
                                                ; switched off: say so rather
                                                ; than leaving whatever the last
                                                ; link attempt wrote there
                                                (t (vb-off)))
                                            ; The staleness check above is the
                                            ; only other thing that clears this,
                                            ; and it only runs while the radio
                                            ; still calls itself connected. A
                                            ; deliberate disconnect - which is
                                            ; how a scan starts - lands here
                                            ; instead, so without this the dash
                                            ; keeps showing the last frame as
                                            ; live for ever and never offers the
                                            ; way back in.
                                            (def d-online (link-data-live))
                                            (sleep 1.0)
                                    })
                                    ; the drain above already yields; this is
                                    ; only to stop a disconnected link
                                    ; spinning the thread
                                    (sleep next-wait)
                        }))
                            ((exit-ok (? a)) nil)
                            (_ (print "vesc ble thread restarted")))
                        (sleep 1.0)
                })
                (def vb-state "running")
                (def vb-thread true)
                (def vb-running true)
                (def vb-linked false)
                true
        })
        })
})

; Prints one line the settings page parses into a device picker, so the
; address never has to be typed by hand.
(defun vb-list () {
        ; a connected peer stops advertising, so let go before looking
        (ble-hold-on)
        (vb-drop)
        (sleep 0.5)
        (trap (ble-scan-start 5))
        (spawn (fn () {
                (sleep 5.5)
                (trap (ble-scan-stop))
                (var s "VBLIST:")
                (loopforeach d (car (cdr (trap (ble-scan-list))))
                    (setq s (str-merge s (ix d 0) "," (ix d 1) ","
                                       (str-from-n (ix d 2) "%d") ";")))
                (def ble-hold false)
                (print s)
        }))
        true
})

(def vb-pick 0)
(defun vb-use (mac) {
        (var old cfg-vb-mac)
        (def vb-pick (+ vb-pick 1))
        (def cfg-vb-mac mac)
        (def esc-ever false)
        (def vb-fwd -1)
        ; choosing a controller means wanting one
        (def vb-paused false)
        ; a fresh choice deserves a fresh verdict
        (def vb-wrong false)
        (def vb-had-uart false)
        (def vb-nocon false)
        (def vb-fails 0)
        (def cfg-vb-en true)
        ; ...and persisting it, which this did not do. vb-mac-save stores the
        ; address but not the flag that decides whether the link thread ever
        ; looks at it, and the only other writer of slot 109 is cfg-save. So
        ; a controller picked on screen worked until the next boot and then
        ; came back as "TAP TO FIND A CONTROLLER" with the right address
        ; already saved - on exactly the machine the picker exists for, one
        ; with no keyboard to fix it from. ab-use has always done this for
        ; the pack; this is the same line.
        (eeprom-store-i 109 1)
        (vb-mac-save)
        ; drop any existing link: a connected controller stops advertising,
        ; so it would never show up in the scan that vb-link runs
        (vb-drop)
        ; letting go of a different controller is no reason to rest
        (if (not (eq old mac)) (def vb-drop-t nil))
        (sleep 0.5)
        ; the thread reconnects to whatever cfg-vb-mac now says, so starting
        ; it is only needed the first time
        (if vb-thread true (vb-start))
        true
})

; A MAC is six bytes, so it packs into two integer eeprom slots rather than
; needing string storage. Kept here beside the code that uses it.
(defun vb-hex (c)
    (cond ((and (>= c 48) (<= c 57)) (- c 48))
          ((and (>= c 65) (<= c 70)) (- c 55))
          ((and (>= c 97) (<= c 102)) (- c 87))
          (t 0)))

(defun vb-mac-bytes (s) {
        (var o (bufcreate 6))
        (if (< (str-len s) 17) nil {
                (looprange i 0 6
                    (bufset-u8 o i (+ (* 16 (vb-hex (bufget-u8 s (* i 3))))
                                      (vb-hex (bufget-u8 s (+ (* i 3) 1))))))
                o
        })
})

(defun vb-mac-save () {
        (var b (vb-mac-bytes cfg-vb-mac))
        (if b {
                (eeprom-store-i 110 (bufget-u32 b 0))
                (eeprom-store-i 111 (bufget-u16 b 4))
                (free b)
                true
        } false)
})

(defun vb-mac-load () {
        (var hi (eeprom-read-i 110))
        (var lo (eeprom-read-i 111))
        (if (or (eq hi nil) (= hi 0) (= hi -1)) false {
                (var b (bufcreate 6))
                (bufset-u32 b 0 hi)
                (bufset-u16 b 4 lo)
                (var s "")
                (looprange i 0 6 {
                        (setq s (str-merge s (str-from-n (bufget-u8 b i) "%02X")))
                        (if (< i 5) (setq s (str-merge s ":")))
                })
                (free b)
                (def cfg-vb-mac s)
                true
        })
})

; Forget clears the live address too, so the link stops now, not at reboot.
(defun vb-forget () {
        (def cfg-vb-mac "")
        (eeprom-store-i 110 0)
        (eeprom-store-i 111 0)
        (def vb-wrong false)
        (def vb-nocon false)
        (def vb-fails 0)
        (vb-drop)
        true
})

(defun vb-raw () { (def vb-dump true) true })

(defun vb-info () (print (list "vesc-ble" vb-state "frames" vb-frames
                               "ago" (secs-since vb-last)
                               "resync" vb-resync "bad-crc" vb-bad-crc
                               "w" vb-h-write "n" vb-h-notify
                               "mac" cfg-vb-mac)))

; Convenience for finding the controller: prints anything advertising, so the
; address can be pasted into the settings page.
(defun vb-scan () {
        (trap (ble-scan-start 6))
        (spawn (fn () {
                (sleep 7.0)
                (loopforeach d (car (cdr (trap (ble-scan-list))))
                    (print d))
                (print "scan done")
        }))
        true
})
@const-end
