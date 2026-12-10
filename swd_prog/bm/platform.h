/*
	Copyright 2019 - 2026 Benjamin Vedder	benjamin@vedder.se

	This file is part of the VESC firmware.

	The VESC firmware is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    The VESC firmware is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <http://www.gnu.org/licenses/>.
    */

#ifndef BLACKMAGIC_PLATFORM_H_
#define BLACKMAGIC_PLATFORM_H_

// Declarations too, so that calls through function pointers do not use
// the GOT, which holds link-time addresses as the lib runs in place.
#pragma GCC visibility push(hidden)

#ifdef ESP_PLATFORM
#include "express/vesc_c_if.h"
typedef int bm_port;
#else
#include "vesc_c_if.h"
#include "stm32f4xx.h"
typedef GPIO_TypeDef *bm_port;
#endif
#include "timing.h"

typedef struct {
	bm_port dio_port;
	int dio_pin;
	bm_port clk_port;
	int clk_pin;
	int delay;
} bm_pins;

// The lib runs in place from flash, so all writable state lives here.
typedef struct {
	bm_pins pins;
	struct target_s *target_list;
	struct target_s *cur_target;
	int olddir;
	bool enabled;
} bm_state;

// ARG needs prog_ptr, which only swd_prog.c sees.
void *bm_arg(void);
#define BM_STATE		((bm_state*)bm_arg())

// Pointers in static tables hold link-time addresses, which start at 0,
// except on Xtensa, where the firmware relocates the lib when loading it.
#ifdef __XTENSA__
#define BM_RELOC(p)		(p)
#else
uint32_t bm_base(void);
#define BM_RELOC(p)		((__typeof__(p))((uint32_t)(p) + bm_base()))
#endif
#define target_list		(BM_STATE->target_list)
#define cortexm_wait_timeout	2000

#define DEBUG(...)

#define malloc(s)		VESC_IF->malloc(s)
#define free(p)			VESC_IF->free(p)
#define calloc(n, s)	bm_calloc((n) * (s))

static inline void *bm_calloc(size_t size) {
	void *p = malloc(size);
	if (p) {
		memset(p, 0, size);
	}
	return p;
}

// Read the pins once per transfer, as ARG is a function call.
#define SWD_PINS		bm_pins _p = BM_STATE->pins
#define SWDIO_PORT		_p.dio_port
#define SWDIO_PIN		_p.dio_pin
#define SWCLK_PORT		_p.clk_port
#define SWCLK_PIN		_p.clk_pin

// Slows down the clock, as long wires need more time for the edges to settle.
static inline __attribute__((always_inline)) void swd_delay(int n) {
	for (int i = 0;i < n;i++) {
		__asm__ volatile ("nop");
	}
}

#ifdef ESP_PLATFORM
#define gpio_set(port, pin)				VESC_IF->gpio_write(pin, 1);swd_delay(_p.delay)
#define gpio_clear(port, pin)			VESC_IF->gpio_write(pin, 0);swd_delay(_p.delay)
#define gpio_get(port, pin)				VESC_IF->gpio_read(pin)
#define SWDIO_MODE_FLOAT()				VESC_IF->gpio_configure(SWDIO_PIN, 0, 1)
#define SWDIO_MODE_DRIVE()				VESC_IF->gpio_configure(SWDIO_PIN, 1, 0)
#else
// Repeated writes stretch the clock like the firmware version did.
#define gpio_set(port, pin)				port->BSRRL = 1u << (pin);port->BSRRL = 1u << (pin);port->BSRRL = 1u << (pin);swd_delay(_p.delay)
#define gpio_clear(port, pin)			port->BSRRH = 1u << (pin);port->BSRRH = 1u << (pin);port->BSRRH = 1u << (pin);swd_delay(_p.delay)
#define gpio_get(port, pin)				((port->IDR >> (pin)) & 1)
#define SWDIO_MODE_FLOAT()				SWDIO_PORT->MODER &= ~(3u << (SWDIO_PIN * 2))
#define SWDIO_MODE_DRIVE()				SWDIO_PORT->MODER |= 1u << (SWDIO_PIN * 2)
#endif
#define gpio_set_val(port, pin, val)	if (val) {gpio_set(port, pin);} else {gpio_clear(port, pin);}

// Avoid collisions with CMSIS definitions
#undef SRAM_BASE
#undef FLASH_CR_PG
#undef FLASH_CR_SER
#undef FLASH_CR_MER
#undef FLASH_CR_STRT
#undef FLASH_CR_EOPIE
#undef FLASH_CR_LOCK
#undef FLASH_SR_BSY
#undef FLASH_OPTCR_OPTLOCK
#undef FLASH_OPTCR_OPTSTRT
#undef FLASH_SR_EOP
#undef FLASH_SR_WRPERR
#undef FLASH_SR_PGSERR
#undef FLASH_CR_SNB_1
#undef FLASH_CR_SNB
#undef DBGMCU_CR_DBG_SLEEP
#undef DBGMCU_CR_DBG_STOP
#undef DBGMCU_CR_DBG_STANDBY
#undef FLASH_SR_PGAERR

#endif /* BLACKMAGIC_PLATFORM_H_ */
