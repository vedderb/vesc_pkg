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

#include "general.h"
#include "target.h"
#include "target_internal.h"
#include "adiv5.h"
#include "libc_min.h"

HEADER

typedef enum {
	SWD_CONNECT = 0,
	SWD_ERASE_FLASH_ALL,
	SWD_WRITE_FLASH,
	SWD_REBOOT,
	SWD_HALT_REQ,
	SWD_DISCONNECT,
	SWD_SET_PINS,
	SWD_MEM_READ,
	SWD_MEM_WRITE,
	SWD_ERASE_UICR,
	SWD_TERMINAL,
	SWD_SET_DELAY,
	SWD_PRINT = 0x80,
} SWD_CMD;

#define MEM_READ_MAX	256
#define LINE_MAX		128
#define OUT_MAX			200

typedef struct {
	bm_state bm;
	struct target_controller tc;
	uint8_t tx[MEM_READ_MAX + 3];
	char line[LINE_MAX + 1];
	uint8_t out[OUT_MAX];
	int out_len;
	bool print_en;
} lib_state;

#define ST		((lib_state*)ARG)

void *bm_arg(void) {
	return ARG;
}

#ifndef __XTENSA__
uint32_t bm_base(void) {
	return PROG_ADDR;
}
#endif

static uint32_t get_u32(const uint8_t *d) {
	return (uint32_t)d[0] << 24 | (uint32_t)d[1] << 16 | (uint32_t)d[2] << 8 | d[3];
}

void platform_delay(uint32_t ms) {
	VESC_IF->sleep_ms(ms);
}

uint32_t platform_time_ms(void) {
	return (uint32_t)(VESC_IF->system_time() * 1000.0f);
}

void platform_srst_set_val(bool assert) {
	(void)assert;
}

bool platform_srst_get_val(void) {
	return false;
}

static void target_destroy_callback(struct target_controller *tc, target *t) {
	(void)tc;

	if (t == ST->bm.cur_target) {
		ST->bm.cur_target = 0;
	}
}

// Output is sent line by line, so that long output does not need a large buffer.
static void out_flush(void) {
	lib_state *s = ST;
	if (s->out_len > 1) {
		VESC_IF->send_app_data(s->out, s->out_len);
	}
	s->out[0] = SWD_PRINT;
	s->out_len = 1;
}

static void out_putc(char c) {
	lib_state *s = ST;
	s->out[s->out_len++] = c;
	if (c == '\n' || s->out_len >= OUT_MAX) {
		out_flush();
	}
}

static void term_printf(const char *fmt, ...) {
	va_list ap;
	va_start(ap, fmt);
	bm_vformat(out_putc, fmt, ap);
	va_end(ap);
}

static void target_printf(struct target_controller *tc, const char *fmt, va_list ap) {
	(void)tc;

	// Only terminal commands print, so that uploads are not slowed down.
	if (ST->print_en) {
		bm_vformat(out_putc, fmt, ap);
	}
}

static int idcode_to_device(uint32_t idcode) {
	int ret = -1;

	switch (idcode) {
	case 0x413: ret = 1; break; // STM32F40x

	case 0x001D: /* nRF51822 (rev 1) QFAA CA/C0 */
	case 0x001E: /* nRF51422 (rev 1) QFAA CA */
	case 0x0020: /* nRF51822 (rev 1) CEAA BA */
	case 0x0024: /* nRF51422 (rev 1) QFAA C0 */
	case 0x002A: /* nRF51822 (rev 2) QFAA FA0 */
	case 0x004A: /* nRF51822 (rev 3) QFAA G1 */
	case 0x002D: /* nRF51422 (rev 2) QFAA DAA */
	case 0x002E: /* nRF51422 (rev 2) QFAA E0 */
	case 0x002F: /* nRF51822 (rev 1) CEAA B0 */
	case 0x0031: /* nRF51422 (rev 1) CEAA A0A */
	case 0x003C: /* nRF51822 (rev 2) QFAA G0 */
	case 0x0057: /* nRF51422 (rev 2) QFAA G2 */
	case 0x0040: /* nRF51822 (rev 2) CEAA CA0 */
	case 0x0044: /* nRF51822 (rev 2) QFAA GC0 */
	case 0x0047: /* nRF51822 (rev 2) CEAA DA0 */
	case 0x004D: /* nRF51822 (rev 2) CEAA D00 */
	case 0x0050: /* nRF51422 (rev 2) CEAA B0 */
	case 0x0072: /* nRF51822 (rev 3) QFAA H0 */
	case 0x0073: /* nRF51422 (rev 3) QFAA F0 */
	case 0x0079: /* nRF51822 (rev 3) CEAA E0 */
	case 0x007A: /* nRF51422 (rev 3) CEAA C0 */
	case 0x008F: /* nRF51822 (rev 3) QFAA H1 */
	case 0x00D1: /* nRF51822 (rev 3) QFAA H2 */
	case 0x0114: /* nRF51802 (rev ?) QFAA A1 */
	case 0x0138: /* nRF51822 (rev 3) QFAA H3 */
		ret = 3; break;
	case 0x0026: /* nRF51822 (rev 1) QFAB AA */
	case 0x0027: /* nRF51822 (rev 1) QFAB A0 */
	case 0x004C: /* nRF51822 (rev 2) QFAB B0 */
	case 0x0061: /* nRF51422 (rev 2) QFAB A00 */
	case 0x007B: /* nRF51822 (rev 3) QFAB C0 */
	case 0x007C: /* nRF51422 (rev 3) QFAB B0 */
	case 0x007D: /* nRF51822 (rev 3) CDAB A0 */
	case 0x007E: /* nRF51422 (rev 3) CDAB A0 */
		ret = 2; break;
	case 0x0071: /* nRF51422 (rev 3) QFAC AB */
	case 0x0083: /* nRF51822 (rev 3) QFAC A0 */
	case 0x0084: /* nRF51422 (rev 3) QFAC A1 */
	case 0x0085: /* nRF51422 (rev 3) QFAC A0 */
	case 0x0086: /* nRF51422 (rev 3) QFAC A1 */
	case 0x0087: /* nRF51822 (rev 3) CFAC A0 */
	case 0x0088: /* nRF51422 (rev 3) CFAC A0 */
	case 0x0169: /* nRF51822 (rev 3) Taiyo EYSGJNZWY*/
		ret = 4; break;
	case 0x00AC: /* nRF52832 Preview QFAA BA0 */
	case 0x00C7: /* nRF52832 (rev 1) QFAA B00 */
	case 0x00E3: /* nRF52832 (rev 1) CIAA B?? */
	case 0x0139: /* nRF52832 (rev 2) ??AA B?0 */
	case 0x0141: /* nRF52832 ?? */
	case 0x0147: /* nRF52832 (rev 2) QFAA E1  */
	case 0x014F: /* nRF52832 (rev 2) CIAA E1  */
		ret = 7; break;
	case 0x00EB: /* nRF52840 Preview QIAA AA0 */
	case 0x0150: /* nRF52840 QIAA C0 */
	case 0x015B: /* nRF52840 ?? */
	case 0x01EB: /* nRF52840 ?? */
		ret = 8; break;

	case 0x422: ret = 9; break; // STM32F30x

	case 0x415: ret = 10; break; // STM32L47x

	case 0x468: ret = 11; break; // STM32G43
	case 0x469: ret = 12; break; // STM32G47
	case 0x479: ret = 13; break; // STM32G49

	default: ret = -2; break;
	}

	return ret;
}

static int swdp_scan_twice(void) {
	int devs = adiv5_swdp_scan();

	if (devs <= 0) {
		devs = adiv5_swdp_scan();
	}

	return devs;
}

#ifdef ESP_PLATFORM
static void set_enabled(bool enabled) {
	bm_state *bm = &ST->bm;

	if (enabled == bm->enabled) {
		return;
	}

	bm->enabled = enabled;
	VESC_IF->gpio_configure(bm->pins.dio_pin, 0, enabled ? 1 : 0);
	VESC_IF->gpio_configure(bm->pins.clk_pin, enabled ? 1 : 0, 0);
	bm->olddir = 0;
}

// The pins are GPIO numbers, as the Express has no VESC_PIN names.
static bool set_pins(int dio, int clk) {
	set_enabled(false);
	ST->bm.pins = (bm_pins){0, dio, 0, clk, ST->bm.pins.delay};
	return true;
}
#else
static void pin_mode(GPIO_TypeDef *port, int pin, uint32_t mode) {
	port->MODER = (port->MODER & ~(3u << (pin * 2))) | (mode << (pin * 2));
}

static void pin_out_setup(GPIO_TypeDef *port, int pin) {
	port->OTYPER &= ~(1u << pin);
	port->OSPEEDR |= 3u << (pin * 2);
	port->PUPDR &= ~(3u << (pin * 2));
}

// While enabled the pins are outputs, so this VESC cannot be programmed over SWD.
static void set_enabled(bool enabled) {
	bm_state *bm = &ST->bm;

	if (enabled == bm->enabled) {
		return;
	}

	bm->enabled = enabled;
	bm_pins p = bm->pins;

	if (enabled) {
		pin_out_setup(p.dio_port, p.dio_pin);
		pin_out_setup(p.clk_port, p.clk_pin);
		pin_mode(p.dio_port, p.dio_pin, 0);
		pin_mode(p.clk_port, p.clk_pin, 1);
		bm->olddir = 0;
	} else {
		pin_mode(p.dio_port, p.dio_pin, 0);
		pin_mode(p.clk_port, p.clk_pin, 0);

		// Input mode does not give the pins back to the SWD peripheral.
		GPIOA->AFR[1] &= ~(0xFFu << 20);
		pin_mode(GPIOA, 13, 2);
		pin_mode(GPIOA, 14, 2);
	}
}

static bool set_pins(VESC_PIN dio, VESC_PIN clk) {
	void *dio_port, *clk_port;
	uint32_t dio_pin, clk_pin;

	if (!VESC_IF->io_get_st_pin(dio, &dio_port, &dio_pin) ||
			!VESC_IF->io_get_st_pin(clk, &clk_port, &clk_pin)) {
		return false;
	}

	set_enabled(false);
	ST->bm.pins = (bm_pins){dio_port, dio_pin, clk_port, clk_pin, ST->bm.pins.delay};
	return true;
}
#endif

static void leave_nrf_debug_mode(void) {
	set_enabled(true);

	if (!target_list) {
		swdp_scan_twice();
	}

	if (target_list && strncmp(target_list[0].driver, "Nordic", 6) == 0) {
		adiv5_dp_write(((ADIv5_AP_t**)target_list[0].priv)[0]->dp, ADIV5_DP_CTRLSTAT, 0);
	}

	set_enabled(false);
}

static void disconnect(void) {
	target *t = ST->bm.cur_target;

	if (t) {
		target_flash_done(t);
		target_detach(t);
		ST->bm.cur_target = 0;
	}

	leave_nrf_debug_mode();
	set_enabled(false);
}

static int connect(void) {
	int ret = -1;

	set_enabled(true);

	if (swdp_scan_twice() > 0) {
		target *t = target_attach_n(1, &ST->tc);
		ST->bm.cur_target = t;

		if (t) {
			ret = idcode_to_device(target_idcode(t));
		}
	}

	if (ret < 0) {
		disconnect();
	}

	return ret;
}

static void display_target(int i, target *t, void *context) {
	(void)context;
	term_printf("%2d   %c  %s\n", i, target_attached(t) ? '*' : ' ', target_driver_name(t));
}

// The Black Magic Probe terminal commands from the VESC firmware.
static void terminal(char *line) {
	const char *argv[10];
	int argc = 0;
	target *t = ST->bm.cur_target;

	for (char *p = line;*p && argc < 10;) {
		while (*p == ' ') {
			*p++ = 0;
		}
		if (*p) {
			argv[argc++] = p;
		}
		while (*p && *p != ' ') {
			p++;
		}
	}

	if (argc == 0) {
		return;
	}

	const char *cmd = argv[0];

	if (strcmp(cmd, "help") == 0) {
		term_printf("bm_swdp_scan - Scan SWD\n");
		term_printf("bm_attach [index] - Attach target\n");
		term_printf("bm_flash_erase [hex_addr] [len] - Erase flash memory\n");
		term_printf("bm_target_help - Show target commands\n");
		term_printf("bm_target_cmd [...] - Run command on target\n");
		term_printf("bm_reset - Reset target\n");
		term_printf("bm_detach - Detach target\n");
		term_printf("bm_map_nrf5_pins [0/1] - Use built-in nRF5 SWD pins\n");
	} else if (strcmp(cmd, "bm_swdp_scan") == 0) {
		set_enabled(true);
		if (swdp_scan_twice() <= 0) {
			term_printf("SW-DP scan failed!\n");
		} else {
			// Scanning frees the targets, so an attached one is attached again to stay connected.
			if (t) {
				ST->bm.cur_target = target_attach_n(1, &ST->tc);
			}
			term_printf("Available Targets:\nNo. Att Driver\n");
			if (!target_foreach(display_target, NULL)) {
				term_printf("No usable targets found.\n");
			}
		}
	} else if (strcmp(cmd, "bm_attach") == 0) {
		if (argc != 2) {
			term_printf("This command requires one argument.\n");
		} else {
			set_enabled(true);
			ST->bm.cur_target = target_attach_n(strtoul(argv[1], NULL, 10), &ST->tc);
			term_printf(ST->bm.cur_target ? "OK!\n" : "Could not attach target.\n");
		}
	} else if (strcmp(cmd, "bm_map_nrf5_pins") == 0) {
#ifdef ESP_PLATFORM
		term_printf("This hardware has no NRF5 SWD pins\n");
#else
		if (argc != 2 || (argv[1][0] != '0' && argv[1][0] != '1')) {
			term_printf("The argument should be 1 or 0.\n");
		} else if (argv[1][0] == '1') {
			term_printf(set_pins(VESC_PIN_NRF_SWDIO, VESC_PIN_NRF_SWCLK) ?
					"Setting NRF5 Pins\n" : "This hardware has no NRF5 SWD pins\n");
		} else {
			set_pins(VESC_PIN_SWDIO, VESC_PIN_SWCLK);
			term_printf("Setting default SWD Pins\n");
		}
#endif
	} else if (!t) {
		term_printf("No target attached\n");
	} else if (strcmp(cmd, "bm_flash_erase") == 0) {
		if (argc != 3) {
			term_printf("This command requires two arguments.\n");
		} else {
			set_enabled(true);
			target_reset(t);
			bool fail = target_flash_erase(t, strtoul(argv[1], NULL, 16), strtoul(argv[2], NULL, 10));
			term_printf(fail ? "Could not erase flash.\n" : "OK!\n");
		}
	} else if (strcmp(cmd, "bm_target_help") == 0) {
		set_enabled(true);
		target_command_help(t);
	} else if (strcmp(cmd, "bm_target_cmd") == 0) {
		set_enabled(true);
		int res = target_command(t, argc - 1, argv + 1);
		if (res == 0) {
			term_printf("Done.\n");
		} else if (res < 0) {
			term_printf("Invalid command\n");
		} else {
			term_printf("Command failed: %d\n", res);
		}
	} else if (strcmp(cmd, "bm_reset") == 0) {
		target_reset(t);
		term_printf("Done.\n");
	} else if (strcmp(cmd, "bm_detach") == 0) {
		target_detach(t);
		ST->bm.cur_target = 0;
		set_enabled(false);
		term_printf("Done.\n");
	} else {
		term_printf("Unknown command: %s\n", cmd);
	}
}

static void data_rx_cb(unsigned char *data, unsigned int len) {
	if (len < 1) {
		return;
	}

	lib_state *s = ST;
	target *t = s->bm.cur_target;
	uint8_t cmd = data[0];
	int res = -1;
	int read_len = 0;

	switch (cmd) {
	case SWD_CONNECT:
		res = connect();
		break;

	case SWD_ERASE_FLASH_ALL:
		if (t) {
			target_reset(t);
			const char *argv[1] = {"erase_mass"};
			res = target_command(t, 1, argv) ? -3 : 1;
		}
		break;

	case SWD_ERASE_UICR:
		if (t) {
			const char *argv[1] = {"erase_uicr"};
			res = target_command(t, 1, argv) ? -3 : 1;
		}
		break;

	case SWD_WRITE_FLASH:
		if (t && len > 5) {
			res = target_flash_write(t, get_u32(data + 1), data + 5, len - 5) ? -2 : 1;
		}
		break;

	case SWD_REBOOT:
		if (t) {
			res = target_flash_done(t) ? -2 : 1;
			target_reset(t);
		}
		break;

	case SWD_HALT_REQ:
		if (t) {
			target_halt_request(t);
		}
		res = 1;
		break;

	case SWD_DISCONNECT:
		disconnect();
		res = 1;
		break;

	case SWD_SET_PINS:
		if (len == 3) {
			res = set_pins(data[1], data[2]) ? 1 : -1;
		}
		break;

	case SWD_MEM_READ:
		if (t && len == 7) {
			read_len = data[5] << 8 | data[6];
			if (read_len > MEM_READ_MAX) {
				read_len = MEM_READ_MAX;
			}

			target_flash_done(t);
			res = target_mem_read(t, s->tx + 3, get_u32(data + 1), read_len) ? -2 : 1;
		}
		break;

	case SWD_MEM_WRITE:
		if (t && len > 5) {
			res = target_mem_write(t, get_u32(data + 1), data + 5, len - 5) ? -2 : 1;
		}
		break;

	case SWD_SET_DELAY:
		if (len == 3) {
			s->bm.pins.delay = data[1] << 8 | data[2];
			res = 1;
		}
		break;

	case SWD_TERMINAL:
		len = len - 1 > LINE_MAX ? LINE_MAX : len - 1;
		memcpy(s->line, data + 1, len);
		s->line[len] = 0;
		s->print_en = true;
		terminal(s->line);
		s->print_en = false;
		out_flush();
		t = s->bm.cur_target;
		// Reports the attached target, as the commands can attach and detach.
		res = t ? idcode_to_device(target_idcode(t)) : 0;
		break;

	default:
		return;
	}

	s->tx[0] = cmd;
	s->tx[1] = (uint16_t)res >> 8;
	s->tx[2] = res;
	VESC_IF->send_app_data(s->tx, 3 + read_len);
}

static void stop(void *arg) {
	(void)arg;
	VESC_IF->set_app_data_handler(0);
	if (ST->bm.cur_target) {
		disconnect();
	}
	set_enabled(false);
	target_list_free();
	free(ARG);
}

INIT_FUN(lib_info *info) {
	INIT_START

	lib_state *s = calloc(1, sizeof(lib_state));
	if (!s) {
		return false;
	}

#ifdef ESP_PLATFORM
	s->bm.pins = (bm_pins){0, -1, 0, -1, 0};
#else
	s->bm.pins = (bm_pins){GPIOA, 13, GPIOA, 14, 0};
#endif
	s->out[0] = SWD_PRINT;
	s->out_len = 1;
	s->tc.destroy_callback = target_destroy_callback;
	s->tc.printf = target_printf;

	info->stop_fun = stop;
	info->arg = s;

	VESC_IF->set_app_data_handler(data_rx_cb);

	return true;
}
