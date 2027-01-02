# The map library only runs on the chip that it is built for
ARCH = esp32
ESP_TARGET = esp32s31
TARGET = map_$(ESP_TARGET)
SOURCES = map.c lowzip.c

VESC_C_LIB_PATH = ../../c_libs/
include $(VESC_C_LIB_PATH)rules.mk

CFLAGS += -O2
