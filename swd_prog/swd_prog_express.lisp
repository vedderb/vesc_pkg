(import "bm/swd_prog_esp32c3.bin" 'lib-esp32c3)
(import "bm/swd_prog_esp32c6.bin" 'lib-esp32c6)
(import "bm/swd_prog_esp32s3.bin" 'lib-esp32s3)
(import "bm/swd_prog_esp32p4.bin" 'lib-esp32p4)

(def target (sysinfo 'hw-target))

(def lib (cond
    ((= (str-cmp target "esp32c3") 0) lib-esp32c3)
    ((= (str-cmp target "esp32c6") 0) lib-esp32c6)
    ((= (str-cmp target "esp32s3") 0) lib-esp32s3)
    ((= (str-cmp target "esp32p4") 0) lib-esp32p4)
    (t nil)
))

(if (eq lib nil)
    (print (str-merge "SWD Programmer: no native lib for " target))
    (load-native-lib lib)
)
