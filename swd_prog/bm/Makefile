SOURCES = swd_prog.c libc_min.c exception.c swdptap.c timing.c \
	target/swdptap_generic.c target/target.c target/adiv5_swdp.c target/adiv5.c \
	target/cortexm.c target/nrf51.c target/stm32f1.c target/stm32f4.c \
	target/stm32h7.c target/stm32l0.c target/stm32l4.c

VESC_C_LIB_PATH = ../../c_libs/

ifdef ESP_TARGET
ARCH = esp32
TARGET = swd_prog_$(ESP_TARGET)
CFLAGS = -I. -Itarget -Wno-unused-parameter -Wno-sign-compare
else
TARGET = swd_prog
USE_OPT = -I. -Itarget -Wno-unused-parameter -Wno-sign-compare
endif

include $(VESC_C_LIB_PATH)rules.mk
