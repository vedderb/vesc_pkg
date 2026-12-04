CROSS_COMPILE ?= arm-none-eabi-
CC = $(CROSS_COMPILE)gcc
OBJCOPY = $(CROSS_COMPILE)objcopy
CFLAGS = -fpic -fvisibility=hidden -Os -Wall -Wextra -std=gnu99 -I. -DIS_VESC_LIB -fomit-frame-pointer -falign-functions=16 -mthumb -fsingle-precision-constant -mfloat-abi=hard -mfpu=fpv4-sp-d16 -mcpu=cortex-m4 -fdata-sections -ffunction-sections
LDFLAGS = -nostartfiles -static -mfloat-abi=hard -mfpu=fpv4-sp-d16 -mcpu=cortex-m4 -Wl,--gc-sections,--undefined=init -T link.ld
HOST_CC ?= cc
all: power_modes.bin
power_modes.bin: code.c modes.h vesc_c_if.h link.ld Makefile
	"$(CC)" $(CFLAGS) -c code.c -o code.o
	"$(CC)" code.o $(LDFLAGS) -lm -o power_modes.elf
	"$(OBJCOPY)" -O binary power_modes.elf power_modes.bin --gap-fill 0x00

test:
	"$(HOST_CC)" -std=c11 -Wall -Wextra -fsanitize=address,undefined test_modes.c -lm -o test_modes.elf
	./test_modes.elf

clean:
	rm -f power_modes.bin power_modes.elf test_modes.elf *.o

.DELETE_ON_ERROR:
.PHONY: all test clean
