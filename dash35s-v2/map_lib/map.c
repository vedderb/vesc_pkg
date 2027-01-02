/*
	Copyright 2026 Benjamin Vedder	benjamin@vedder.se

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

// Reads and draws the maps that ../map_builder makes. The README there describes the files.
//
// All memory is one block that is taken when the script starts, as LispBM needs long to find large blocks and its
// memory gets fragmented later. From the start of the block:
//   index of the map | unpacked cells, without space between them | free | packed cell while it is read | water | image
//
// A thread draws to the image in the block. While it does, render_state is RENDER_BUSY and only the thread uses the map,
// the block and the request. Otherwise only the extensions do, so nothing has to be locked.

#include "express/vesc_c_if.h"
#include "lowzip.h"

#include <string.h>

HEADER

#define PI             3.14159265f
#define EARTH_RADIUS   6378137.0f
#define MAX_LATITUDE   850000000 // In 1e-7 degrees
#define MAX_LONGITUDE  1800000000
#define CELL_SIZE      16384
#define QUANTUM        4
#define MAX_CELL_COORD (21000000 / CELL_SIZE + 1)
#define MAX_MAP_CELLS  200000
#define MAX_ROAD_POINTS 128
#define MAX_IMAGE_DIM  2048
#define MAX_CACHED     16
#define MAX_LABELS     48
#define MAX_NAME       28
#define MAX_CHAR       0x17f // The last one in the font, see ../font/make_map_font.lbm
#define IMAGE_HEADER   5
#define IMAGE_RGB565   16
#define COLOR_NUM      10

// The numbers in the file. Map builder sorts the roads by them, so the last one is drawn on top.
typedef enum {
	ROAD_TRACK = 0,
	ROAD_FOOTPATH,
	ROAD_STAIRS,
	ROAD_SMALL,
	ROAD_LARGE,
	ROAD_MOTORWAY,
	ROAD_CYCLEWAY,
	ROAD_KINDS
} road_kind_t;

// Bits 4 to 7 are free, for example for the surface
#define ROAD_KIND_MASK 0x0f

// Half of the width in pixels. Without an outline the background is seen at the sides.
static const struct {
	float outline, fill;
	uint8_t dash, gap;
} road_styles[ROAD_KINDS] = {
	[ROAD_TRACK] = {0, 1.0f, 7, 4},
	[ROAD_FOOTPATH] = {0, 1.0f, 3, 3},
	[ROAD_STAIRS] = {0, 3.0f, 2, 2},
	[ROAD_SMALL] = {3.0f, 2.0f, 0, 0},
	[ROAD_LARGE] = {4.0f, 3.0f, 0, 0},
	[ROAD_MOTORWAY] = {4.0f, 3.0f, 0, 0},
	[ROAD_CYCLEWAY] = {2.5f, 1.5f, 0, 0},
};

typedef struct {
	int32_t x, y;
} point_t;

// Same as in the file
typedef struct {
	int32_t x, y;
	uint32_t offset;
	uint32_t compressed_size;
	uint32_t size;
	uint32_t crc;
} cell_entry_t;

typedef struct {
	uint8_t *data;
	uint32_t size, index, used;
} cached_cell_t;

typedef struct {
	point_t origin; // In units of QUANTUM
	const uint8_t *water, *roads, *labels, *end;
	uint32_t ring_count, road_count, label_count;
} cell_t;

typedef struct {
	int16_t x, y, width;
	uint8_t length, name[MAX_NAME];
} label_t;

// A font from ttf-prepare in LispBM
typedef struct {
	const uint8_t *glyphs[MAX_CHAR + 1]; // For each character, as searching for them in the font is slow
	int ascent, height; // From the top of a line to the line that the letters stand on, and of the line
} font_t;

typedef struct {
	int advance, left, top, width, height;
	const uint8_t *pixels; // 2 bits each, from the background to the color of the text
} glyph_t;

// Colors are RGB565 as in the image, with the high byte first
typedef struct {
	int width, height, zoom;
	int32_t left, bottom, right, top; // What is visible, in meters of the projection
	int32_t cx, cy;
	float scale, middle_x, middle_y;  // Pixels for each meter, and where cx and cy are in the image
	uint16_t background, outline, water, text;
	uint16_t roads[ROAD_KINDS];
} view_t;

enum {
	RENDER_FAILED = -1,
	RENDER_IDLE,
	RENDER_BUSY,
	RENDER_READY,
};

typedef struct {
	uint8_t *memory;
	uint32_t memory_size;
	font_t font;

	lib_file file;
	const cell_entry_t *index;
	uint32_t cell_num;
	cached_cell_t cached[MAX_CACHED]; // In the order that they have in the memory
	int cached_num;
	uint32_t use_count;

	lib_thread thread;
	lib_semaphore start;
	volatile int render_state;
	view_t view;
	uint16_t *image;
	uint8_t *water_mask; // One bit for each pixel of the image
	systime_t last_pause;

	lowzip_state inflater;
	point_t road[MAX_ROAD_POINTS];
	label_t labels[MAX_LABELS];
	int label_num;
} map_t;

static int min(int a, int b) {
	return a < b ? a : b;
}

static int max(int a, int b) {
	return a > b ? a : b;
}

static float minf(float a, float b) {
	return a < b ? a : b;
}

static float maxf(float a, float b) {
	return a > b ? a : b;
}

static int floor_to_int(float x) {
	int i = (int)x;
	return (float)i > x ? i - 1 : i;
}

static int ceil_to_int(float x) {
	return -floor_to_int(-x);
}

static int round_to_int(float x) {
	return floor_to_int(x + 0.5f);
}

static float square_root(float x) {
	asm("fsqrt.s %0, %0" : "+f"(x));
	return x;
}

static uint32_t read_u16(const uint8_t *p) {
	return p[0] | p[1] << 8;
}

static uint32_t read_u32(const uint8_t *p) {
	return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24;
}

static uint32_t crc32(const uint8_t *data, uint32_t len) {
	static const uint32_t table[16] = {
		0x00000000, 0x1db71064, 0x3b6e20c8, 0x26d930ac, 0x76dc4190, 0x6b6b51f4, 0x4db26158, 0x5005713c,
		0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c, 0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c};
	uint32_t crc = 0xffffffff;
	for (uint32_t i = 0; i < len; i++) {
		crc = table[(crc ^ data[i]) & 15] ^ (crc >> 4);
		crc = table[(crc ^ (data[i] >> 4)) & 15] ^ (crc >> 4);
	}
	return ~crc;
}

// Reads one number. They are stored in 1 to 5 bytes, with the sign in the lowest bit.
static bool read_number(const uint8_t **p, const uint8_t *end, int32_t *value) {
	uint32_t n = 0;
	for (int shift = 0; shift <= 28; shift += 7) {
		if (*p >= end) {
			return false;
		}

		uint8_t b = *(*p)++;
		if (shift == 28 && (b & 0xf0)) {
			return false;
		}

		n |= (uint32_t)(b & 127) << shift;
		if (!(b & 128)) {
			*value = (int32_t)((n >> 1) ^ -(n & 1));
			return true;
		}
	}
	return false;
}

// Lets other threads with the same priority run, and returns false when the library is unloaded
static bool keep_going(map_t *m) {
	if (VESC_IF->system_time_ticks() - m->last_pause < SYSTEM_TICK_RATE_HZ / 20) {
		return true;
	}
	VESC_IF->sleep_ticks(1);
	m->last_pause = VESC_IF->system_time_ticks();
	return !VESC_IF->should_terminate();
}

static void close_map(map_t *m) {
	if (m->file) {
		VESC_IF->file_close(m->file);
	}
	m->file = NULL;
	m->cell_num = 0;
	m->cached_num = 0;
}

static bool read_index(map_t *m) {
	uint8_t header[12];
	int32_t file_size = VESC_IF->file_seek(m->file, 0, 2);
	if (file_size < (int32_t)sizeof(header) || VESC_IF->file_seek(m->file, 0, 0) != 0 ||
			VESC_IF->file_read(m->file, header, sizeof(header)) != sizeof(header) || memcmp(header, "NVA\2", 4) != 0) {
		return false;
	}

	uint32_t num = read_u32(header + 4);
	uint32_t bytes = num * sizeof(cell_entry_t);
	if (num == 0 || num > MAX_MAP_CELLS || bytes > m->memory_size) {
		return false;
	}

	if (VESC_IF->file_read(m->file, m->memory, bytes) != bytes || crc32(m->memory, bytes) != read_u32(header + 8)) {
		return false;
	}

	const cell_entry_t *index = (const cell_entry_t*)m->memory;
	uint32_t offset = sizeof(header) + bytes;
	for (uint32_t i = 0; i < num; i++) {
		const cell_entry_t *e = &index[i];
		if (e->offset != offset || e->compressed_size == 0 || e->compressed_size > (uint32_t)file_size - offset ||
				e->x < -MAX_CELL_COORD || e->x > MAX_CELL_COORD || e->y < -MAX_CELL_COORD || e->y > MAX_CELL_COORD) {
			return false;
		}
		offset += e->compressed_size;
	}

	m->index = index;
	m->cell_num = num;
	return offset == (uint32_t)file_size;
}

static void forget_cell(map_t *m, int i) {
	cached_cell_t *c = &m->cached[i];
	cached_cell_t *last = &m->cached[m->cached_num - 1];
	uint32_t size = c->size;
	memmove(c->data, c->data + size, last->data + last->size - (c->data + size));

	m->cached_num--;
	for (; i < m->cached_num; i++) {
		m->cached[i] = m->cached[i + 1];
		m->cached[i].data -= size;
	}
}

typedef struct {
	const uint8_t *data;
	uint32_t size;
} packed_t;

static unsigned int read_packed(void *user, unsigned int offset) {
	packed_t *packed = user;
	return offset < packed->size ? packed->data[offset] : 0x100;
}

// The unpacked cell stays where it is until the next call
static const uint8_t *get_cell(map_t *m, uint32_t index) {
	for (int i = 0; i < m->cached_num; i++) {
		if (m->cached[i].index == index) {
			m->cached[i].used = ++m->use_count;
			return m->cached[i].data;
		}
	}

	const cell_entry_t *e = &m->index[index];
	uint8_t *start = m->memory + m->cell_num * sizeof(cell_entry_t);
	uint8_t *end = m->water_mask;
	if (end < start || e->size > m->memory_size || e->compressed_size > m->memory_size) {
		return NULL;
	}

	uint32_t size = (e->size + 3) & ~3u;
	for (;;) {
		uint8_t *data = start;
		if (m->cached_num > 0) {
			cached_cell_t *last = &m->cached[m->cached_num - 1];
			data = last->data + last->size;
		}
		if (data <= end && (uint32_t)(end - data) >= size + e->compressed_size && m->cached_num < MAX_CACHED) {
			start = data;
			break;
		}
		if (m->cached_num == 0) {
			return NULL;
		}

		int oldest = 0;
		for (int i = 1; i < m->cached_num; i++) {
			if (m->cached[i].used < m->cached[oldest].used) {
				oldest = i;
			}
		}
		forget_cell(m, oldest);
	}

	packed_t packed = {end - e->compressed_size, e->compressed_size};
	if (VESC_IF->file_seek(m->file, e->offset, 0) < 0 ||
			VESC_IF->file_read(m->file, (void*)packed.data, packed.size) != packed.size) {
		return NULL;
	}

	memset(&m->inflater, 0, sizeof(m->inflater));
	m->inflater.udata = &packed;
	m->inflater.read_callback = read_packed;
	m->inflater.zip_length = packed.size;
	m->inflater.output_start = m->inflater.output_next = start;
	m->inflater.output_end = start + e->size;
	lowzip_inflate_raw(&m->inflater);
	if (m->inflater.have_error || m->inflater.output_next != m->inflater.output_end || crc32(start, e->size) != e->crc) {
		return NULL;
	}

	m->cached[m->cached_num++] = (cached_cell_t){start, size, index, ++m->use_count};
	return start;
}

static bool read_cell(cell_t *cell, const cell_entry_t *entry, const uint8_t *data) {
	const uint32_t header_size = 20;
	if (entry->size < header_size) {
		return false;
	}

	uint32_t road_size = read_u32(data + 4);
	uint32_t water_size = read_u32(data + 16);
	uint32_t left = entry->size - header_size;
	if (road_size > left || water_size > left - road_size) {
		return false;
	}

	cell->origin = (point_t){entry->x * (CELL_SIZE / QUANTUM), entry->y * (CELL_SIZE / QUANTUM)};
	cell->road_count = read_u32(data);
	cell->label_count = read_u32(data + 8);
	cell->ring_count = read_u32(data + 12);
	cell->water = data + header_size;
	cell->roads = cell->water + water_size;
	cell->labels = cell->roads + road_size;
	cell->end = data + entry->size;
	return true;
}

// The position in the image. Float is exact enough from the middle of it, and the processor is slow with double.
static float image_x(const view_t *v, int32_t x) {
	return (float)(x - v->cx) * v->scale + v->middle_x;
}

static float image_y(const view_t *v, int32_t y) {
	return (float)(v->cy - y) * v->scale + v->middle_y;
}

static void fill_row(map_t *m, int x0, int x1, int y, uint16_t color) {
	if (y < 0 || y >= m->view.height) {
		return;
	}

	uint16_t *row = m->image + y * m->view.width;
	x1 = min(x1, m->view.width - 1);
	for (int x = max(x0, 0); x <= x1; x++) {
		row[x] = color;
	}
}

static void fill_triangle(map_t *m, point_t a, point_t b, point_t c, uint16_t color) {
	point_t tmp;
	if (a.y > b.y) { tmp = a; a = b; b = tmp; }
	if (b.y > c.y) { tmp = b; b = c; c = tmp; }
	if (a.y > b.y) { tmp = a; a = b; b = tmp; }
	if (a.y == c.y) {
		return;
	}

	// 8 bits are after the decimal point
	int long_step = (c.x - a.x) * 256 / (c.y - a.y);
	int long_x = a.x * 256;

	if (b.y > a.y) {
		int step = (b.x - a.x) * 256 / (b.y - a.y);
		int x = a.x * 256;
		for (int y = a.y; y < b.y; y++) {
			fill_row(m, min(x, long_x) >> 8, max(x, long_x) >> 8, y, color);
			x += step;
			long_x += long_step;
		}
	}

	int step = c.y > b.y ? (c.x - b.x) * 256 / (c.y - b.y) : 0;
	int x = b.x * 256;
	for (int y = b.y; y <= c.y; y++) {
		fill_row(m, min(x, long_x) >> 8, max(x, long_x) >> 8, y, color);
		x += step;
		long_x += long_step;
	}
}

// Cuts off what is outside of the image, and returns false when nothing is left
static bool clip_line(float *x0, float *y0, float *x1, float *y1, float width, float height) {
	float dx = *x1 - *x0;
	float dy = *y1 - *y0;
	float first = 0;
	float last = 1;
	const float p[] = {-dx, dx, -dy, dy};
	const float q[] = {*x0, width - *x0, *y0, height - *y0};

	for (int i = 0; i < 4; i++) {
		if (p[i] == 0) {
			if (q[i] < 0) {
				return false;
			}
			continue;
		}

		float t = q[i] / p[i];
		if (p[i] < 0) {
			first = maxf(first, t);
		} else {
			last = minf(last, t);
		}
		if (first > last) {
			return false;
		}
	}

	*x1 = *x0 + last * dx;
	*y1 = *y0 + last * dy;
	*x0 += first * dx;
	*y0 += first * dy;
	return true;
}

static void draw_line(map_t *m, float x0, float y0, float x1, float y1, float half_width, uint16_t color) {
	// Moved so that the ends outside of the image are not seen
	x0 += half_width;
	y0 += half_width;
	x1 += half_width;
	y1 += half_width;
	if (!clip_line(&x0, &y0, &x1, &y1, m->view.width - 1 + 2 * half_width, m->view.height - 1 + 2 * half_width)) {
		return;
	}
	x0 -= half_width;
	y0 -= half_width;
	x1 -= half_width;
	y1 -= half_width;

	float dx = x1 - x0;
	float dy = y1 - y0;
	float length = square_root(dx * dx + dy * dy);
	if (length < 0.5f) {
		return;
	}

	float nx = -dy * half_width / length;
	float ny = dx * half_width / length;
	point_t a = {round_to_int(x0 + nx), round_to_int(y0 + ny)};
	point_t b = {round_to_int(x1 + nx), round_to_int(y1 + ny)};
	point_t c = {round_to_int(x1 - nx), round_to_int(y1 - ny)};
	point_t d = {round_to_int(x0 - nx), round_to_int(y0 - ny)};
	fill_triangle(m, a, b, c, color);
	fill_triangle(m, a, c, d, color);
}

static void draw_road(map_t *m, int count, road_kind_t kind, bool fill) {
	float half_width = fill ? road_styles[kind].fill : road_styles[kind].outline;
	uint16_t color = fill ? m->view.roads[kind] : m->view.outline;
	if (half_width <= 0) {
		return;
	}

	int dash = road_styles[kind].dash;
	int period = dash + road_styles[kind].gap;
	float travelled = 0;
	float prev_x = round_to_int(image_x(&m->view, m->road[0].x));
	float prev_y = round_to_int(image_y(&m->view, m->road[0].y));

	for (int i = 1; i < count; i++) {
		float x = round_to_int(image_x(&m->view, m->road[i].x));
		float y = round_to_int(image_y(&m->view, m->road[i].y));

		if (!dash) {
			draw_line(m, prev_x, prev_y, x, y, half_width, color);
		} else {
			float dx = x - prev_x;
			float dy = y - prev_y;
			float length = square_root(dx * dx + dy * dy);
			bool outside = (x < 0 && prev_x < 0) || (x > m->view.width && prev_x > m->view.width) ||
				(y < 0 && prev_y < 0) || (y > m->view.height && prev_y > m->view.height);

			for (float from = -travelled; !outside && from < length; from += period) {
				float a = maxf(from, 0) / length;
				float b = minf(from + dash, length) / length;
				if (b > a) {
					draw_line(m, prev_x + a * dx, prev_y + a * dy, prev_x + b * dx, prev_y + b * dy, half_width, color);
				}
			}

			// The dashes go on in the next part of the road
			travelled += length;
			travelled -= (int)(travelled / period) * period;
		}

		prev_x = x;
		prev_y = y;
	}
}

// Reads a road to m->road. Returns the number of points, or 0 when the file is damaged.
static int read_road(map_t *m, const uint8_t **p, const cell_t *cell, bool *visible) {
	int32_t count;
	if (!read_number(p, cell->labels, &count) || count < 2 || count > MAX_ROAD_POINTS) {
		return 0;
	}

	int64_t x = cell->origin.x;
	int64_t y = cell->origin.y;
	point_t low = {INT32_MAX, INT32_MAX};
	point_t high = {INT32_MIN, INT32_MIN};

	for (int i = 0; i < count; i++) {
		int32_t dx, dy;
		if (!read_number(p, cell->labels, &dx) || !read_number(p, cell->labels, &dy)) {
			return 0;
		}

		x += dx;
		y += dy;
		if (x < -5250000 || x > 5250000 || y < -5250000 || y > 5250000) {
			return 0;
		}

		point_t point = {(int32_t)x * QUANTUM, (int32_t)y * QUANTUM};
		m->road[i] = point;
		low.x = min(low.x, point.x);
		low.y = min(low.y, point.y);
		high.x = max(high.x, point.x);
		high.y = max(high.y, point.y);
	}

	*visible = high.x >= m->view.left && low.x <= m->view.right && high.y >= m->view.bottom && low.y <= m->view.top;
	return count;
}

static bool draw_roads(map_t *m, const cell_t *cell) {
	for (int pass = 0; pass < 2; pass++) {
		const uint8_t *p = cell->roads;
		for (uint32_t i = 0; i < cell->road_count; i++) {
			if (((i & 255) == 0 && !keep_going(m)) || p == cell->labels) {
				return false;
			}

			unsigned int kind = *p++ & ROAD_KIND_MASK;
			bool visible;
			int count = read_road(m, &p, cell, &visible);
			if (count == 0) {
				return false;
			}

			// Kinds from a newer map builder are left out
			if (visible && kind < ROAD_KINDS) {
				draw_road(m, count, kind, pass == 1);
			}
		}

		if (p != cell->labels) {
			return false;
		}
	}
	return true;
}

// Water is stored as the outlines of lakes and of the islands in them. For each row of pixels that an outline crosses,
// the bit where it does is inverted. A pixel is water when the number of bits that are set from the left up to it is
// odd. That works for any shape and needs no memory for the points.
static void mark_edge(map_t *m, float x0, float y0, float x1, float y1) {
	const int width = m->view.width;
	if (y0 > y1) {
		float x = x0, y = y0;
		x0 = x1;
		y0 = y1;
		x1 = x;
		y1 = y;
	}

	// The rows that have their middle between the ends
	int first = ceil_to_int(maxf(y0, 0) - 0.5f);
	int last = ceil_to_int(minf(y1, m->view.height) - 0.5f);
	float slope = first < last ? (x1 - x0) / (y1 - y0) : 0;

	for (int row = first; row < last; row++) {
		int x = ceil_to_int(x0 + (row + 0.5f - y0) * slope - 0.5f);
		if (x < width) {
			unsigned int bit = row * width + max(x, 0);
			m->water_mask[bit >> 3] ^= 1 << (bit & 7);
		}
	}
}

static bool mark_water(map_t *m, const cell_t *cell) {
	const uint8_t *p = cell->water;
	unsigned int total = 0;

	for (uint32_t i = 0; i < cell->ring_count; i++) {
		int32_t count;
		if (!read_number(&p, cell->roads, &count) || count < 3) {
			return false;
		}

		int32_t x = 0, y = 0;
		float first_x = 0, first_y = 0, prev_x = 0, prev_y = 0;
		for (int j = 0; j < count; j++) {
			int32_t dx, dy;
			if (((total++ & 255) == 0 && !keep_going(m)) ||
					!read_number(&p, cell->roads, &dx) || !read_number(&p, cell->roads, &dy)) {
				return false;
			}

			// The water of a cell does not go outside of it
			if (dx < -CELL_SIZE || dx > CELL_SIZE || dy < -CELL_SIZE || dy > CELL_SIZE) {
				return false;
			}
			x += dx;
			y += dy;
			if (x < 0 || x > CELL_SIZE / QUANTUM || y < 0 || y > CELL_SIZE / QUANTUM) {
				return false;
			}

			float px = image_x(&m->view, (cell->origin.x + x) * QUANTUM);
			float py = image_y(&m->view, (cell->origin.y + y) * QUANTUM);
			if (j == 0) {
				first_x = px;
				first_y = py;
			} else {
				mark_edge(m, prev_x, prev_y, px, py);
			}
			prev_x = px;
			prev_y = py;
		}
		mark_edge(m, prev_x, prev_y, first_x, first_y);
	}

	return p == cell->roads;
}

static void fill_water(map_t *m) {
	unsigned int bit = 0;
	for (int y = 0; y < m->view.height; y++) {
		bool water = false;
		for (int x = 0; x < m->view.width; x++, bit++) {
			water ^= (m->water_mask[bit >> 3] >> (bit & 7)) & 1;
			if (water) {
				m->image[bit] = m->view.water;
			}
		}
	}
}

static int read_i32_be(const uint8_t *p) {
	return (int32_t)((uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]);
}

static float read_float_be(const uint8_t *p) {
	union { int32_t i; float f; } u = {read_i32_be(p)};
	return u.f;
}

// Tables with a name, their size and the data come after a header. There is a table for kerning too, which is empty
// in fonts that are made with FreeType.
static bool read_font(font_t *font, const uint8_t *data, uint32_t size) {
	const uint32_t header_size = 9;
	if (size < header_size || memcmp(data + 4, "font", 5) != 0) {
		return false;
	}

	bool has_glyphs = false;
	font->height = 0;
	uint32_t pos = header_size;
	while (pos + 20 < size) {
		const char *name = (const char*)data + pos;
		pos += strlen(name) + 1;
		const uint8_t *table = data + pos + 4;
		if (strcmp(name, "lmtx") == 0) {
			font->ascent = round_to_int(read_float_be(table));
			font->height = font->ascent - round_to_int(read_float_be(table + 4));
		} else if (strcmp(name, "glyphs") == 0) {
			const int indexed4 = 2;
			int num = read_i32_be(table);
			if (read_i32_be(table + 4) != indexed4) {
				return false;
			}

			const uint8_t *glyph = table + 8;
			for (int i = 0; i < num; i++) {
				int code = read_i32_be(glyph);
				if (code >= 0 && code <= MAX_CHAR) {
					font->glyphs[code] = glyph;
				}
				glyph += 24 + (read_i32_be(glyph + 16) * read_i32_be(glyph + 20) + 3) / 4;
			}
			has_glyphs = true;
		}
		pos += 4 + read_i32_be(data + pos);
	}
	return has_glyphs && font->height > 0;
}

static bool find_glyph(const font_t *font, uint32_t code, glyph_t *glyph) {
	const uint8_t *p = code <= MAX_CHAR ? font->glyphs[code] : NULL;
	if (!p) {
		return false;
	}

	glyph->advance = round_to_int(read_float_be(p + 4));
	glyph->left = round_to_int(read_float_be(p + 8));
	glyph->top = font->ascent + read_i32_be(p + 12);
	glyph->width = read_i32_be(p + 16);
	glyph->height = read_i32_be(p + 20);
	glyph->pixels = p + 24;
	return true;
}

// Reads one character of UTF-8. The ones that need more than two bytes are not in the font.
static uint32_t next_char(const uint8_t **p, const uint8_t *end) {
	uint32_t c = *(*p)++;
	if (c >= 0xc0 && c < 0xe0 && *p < end) {
		c = (c & 0x1f) << 6 | (*(*p)++ & 0x3f);
	}
	return c;
}

// Keeps the name to draw it after the roads, when it is inside of the image and not over another one
static void place_label(map_t *m, int x, int y, int length, const uint8_t *name) {
	if (m->label_num == MAX_LABELS || x < 0 || y < 0 || x >= m->view.width || y >= m->view.height) {
		return;
	}

	int width = 0;
	int height = m->font.height;
	glyph_t glyph;
	for (const uint8_t *p = name; p < name + length;) {
		if (find_glyph(&m->font, next_char(&p, name + length), &glyph)) {
			width += glyph.advance;
		}
	}

	x -= width / 2;
	y -= height / 2;
	if (x < 1 || y < 1 || x + width >= m->view.width || y + height >= m->view.height) {
		return;
	}

	for (int i = 0; i < m->label_num; i++) {
		const label_t *other = &m->labels[i];
		if (x < other->x + other->width + 2 && x + width + 2 > other->x &&
				y < other->y + height + 2 && y + height + 2 > other->y) {
			return;
		}
	}

	label_t *label = &m->labels[m->label_num++];
	label->x = x;
	label->y = y;
	label->width = width;
	label->length = length;
	memcpy(label->name, name, length);
}

static bool read_labels(map_t *m, const cell_t *cell) {
	const uint8_t *p = cell->labels;
	for (uint32_t i = 0; i < cell->label_count; i++) {
		if (cell->end - p < 6) {
			return false;
		}

		int32_t dx = read_u16(p), dy = read_u16(p + 2);
		int zoom = p[4], length = p[5];
		p += 6;
		if (length == 0 || length > MAX_NAME || cell->end - p < length || dx >= CELL_SIZE || dy >= CELL_SIZE) {
			return false;
		}

		if (zoom <= m->view.zoom) {
			float x = image_x(&m->view, cell->origin.x * QUANTUM + dx);
			float y = image_y(&m->view, cell->origin.y * QUANTUM + dy);
			place_label(m, round_to_int(x), round_to_int(y), length, p);
		}
		p += length;
	}
	return p == cell->end;
}

// The color between two others, 0 to 3 is how much there is of b
static uint16_t mix_colors(uint16_t a, uint16_t b, int part) {
	a = a >> 8 | a << 8;
	b = b >> 8 | b << 8;
	int red = ((a >> 11) * (3 - part) + (b >> 11) * part) / 3;
	int green = ((a >> 5 & 63) * (3 - part) + (b >> 5 & 63) * part) / 3;
	int blue = ((a & 31) * (3 - part) + (b & 31) * part) / 3;
	uint16_t c = red << 11 | green << 5 | blue;
	return c >> 8 | c << 8;
}

// Each name is drawn twice. First with the color of the background and one pixel larger on all sides, so that it can be
// read on top of roads, and then with the color of the text.
static void draw_labels(map_t *m) {
	const view_t *v = &m->view;
	for (int i = 0; i < m->label_num; i++) {
		const label_t *label = &m->labels[i];
		for (int pass = 0; pass < 2; pass++) {
			int left = label->x;
			for (const uint8_t *p = label->name; p < label->name + label->length;) {
				glyph_t glyph;
				if (!find_glyph(&m->font, next_char(&p, label->name + label->length), &glyph)) {
					continue;
				}

				for (int k = 0; k < glyph.width * glyph.height; k++) {
					int part = glyph.pixels[k >> 2] >> (6 - 2 * (k & 3)) & 3;
					int x = left + glyph.left + k % glyph.width;
					int y = label->y + glyph.top + k / glyph.width;
					if (part == 0 || x < 1 || y < 1 || x >= v->width - 1 || y >= v->height - 1) {
						continue;
					}

					uint16_t *pixel = &m->image[y * v->width + x];
					if (pass == 1) {
						*pixel = mix_colors(*pixel, v->text, part);
					} else {
						for (int row = -1; row <= 1; row++) {
							for (int column = -1; column <= 1; column++) {
								pixel[row * v->width + column] = v->background;
							}
						}
					}
				}
				left += glyph.advance;
			}
		}
	}
}

// The cell of a coordinate. Division rounds towards 0, so it is done with positive numbers.
static int cell_at(int32_t x) {
	return (x + MAX_CELL_COORD * CELL_SIZE) / CELL_SIZE - MAX_CELL_COORD;
}

static bool render(map_t *m) {
	const view_t *v = &m->view;
	const int pixels = v->width * v->height;
	m->last_pause = VESC_IF->system_time_ticks();
	m->label_num = 0;
	for (int i = 0; i < pixels; i++) {
		m->image[i] = v->background;
	}
	memset(m->water_mask, 0, (pixels + 7) / 8);

	int left = cell_at(v->left), right = cell_at(v->right);
	int bottom = cell_at(v->bottom), top = cell_at(v->top);

	// The water of all cells comes first, as a road can go over the border of a cell
	for (int pass = 0; pass < 2; pass++) {
		for (uint32_t i = 0; i < m->cell_num; i++) {
			const cell_entry_t *entry = &m->index[i];
			if (entry->x < left || entry->x > right || entry->y < bottom || entry->y > top) {
				continue;
			}

			cell_t cell;
			const uint8_t *data = get_cell(m, i);
			if (!data || !read_cell(&cell, entry, data)) {
				return false;
			}

			if (pass == 0) {
				if (!mark_water(m, &cell)) {
					return false;
				}
			} else if (!draw_roads(m, &cell) || !read_labels(m, &cell)) {
				return false;
			}
		}

		if (pass == 0) {
			fill_water(m);
		}
	}

	draw_labels(m);
	return true;
}

static void render_thread(void *arg) {
	map_t *m = arg;
	VESC_IF->thread_set_priority(-2);

	while (!VESC_IF->should_terminate()) {
		if (!VESC_IF->sem_wait_to(m->start, SYSTEM_TICK_RATE_HZ / 10)) {
			continue;
		}

		bool ok = render(m);
		__sync_synchronize(); // The image comes before the state, also for the other core
		m->render_state = ok ? RENDER_READY : RENDER_FAILED;
	}
}

static lbm_value nil_or_true(bool value) {
	return value ? VESC_IF->lbm_enc_sym_true : VESC_IF->lbm_enc_sym_nil;
}

// (ext-map-open path) -> t, or nil when it is not a map that this version can read, or while a map is drawn
static lbm_value ext_open(lbm_value *args, lbm_uint count) {
	map_t *m = ARG;
	char *path = count == 1 ? VESC_IF->lbm_dec_str(args[0]) : NULL;
	if (!path) {
		return VESC_IF->lbm_enc_sym_terror;
	}
	if (m->render_state == RENDER_BUSY) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	close_map(m);
	m->render_state = RENDER_IDLE;
	m->file = VESC_IF->file_open(path, "rb");
	bool ok = m->file && read_index(m);
	if (!ok) {
		close_map(m);
	}
	return nil_or_true(ok);
}

// (ext-map-close) -> t, or nil while a map is drawn
static lbm_value ext_close(lbm_value *args, lbm_uint count) {
	(void)args; (void)count;
	map_t *m = ARG;
	if (m->render_state == RENDER_BUSY) {
		return VESC_IF->lbm_enc_sym_nil;
	}
	close_map(m);
	m->render_state = RENDER_IDLE;
	return VESC_IF->lbm_enc_sym_true;
}

// The pixels and the size of an rgb565 image of LispBM, NULL for other values
static uint8_t *decode_image(lbm_value value, int *width, int *height) {
	if (!VESC_IF->lbm_is_byte_array_rw(value)) {
		return NULL;
	}

	lbm_array_header_t *array = (lbm_array_header_t*)VESC_IF->lbm_car(value);
	uint8_t *data = (uint8_t*)array->data;
	if (array->size < IMAGE_HEADER || data[4] != IMAGE_RGB565) {
		return NULL;
	}

	*width = data[0] << 8 | data[1];
	*height = data[2] << 8 | data[3];
	if (*width == 0 || *height == 0 || *width > MAX_IMAGE_DIM || *height > MAX_IMAGE_DIM ||
			array->size < (lbm_uint)(IMAGE_HEADER + *width * *height * 2)) {
		return NULL;
	}
	return data + IMAGE_HEADER;
}

static uint16_t to_rgb565(uint32_t color) {
	uint16_t c = (color >> 8 & 0xf800) | (color >> 5 & 0x07e0) | (color >> 3 & 0x001f);
	return c >> 8 | c << 8;
}

static bool decode_colors(lbm_value list, view_t *v) {
	uint32_t colors[COLOR_NUM];
	for (int i = 0; i < COLOR_NUM; i++) {
		if (!VESC_IF->lbm_is_cons(list) || !VESC_IF->lbm_is_number(VESC_IF->lbm_car(list))) {
			return false;
		}
		colors[i] = VESC_IF->lbm_dec_as_u32(VESC_IF->lbm_car(list));
		list = VESC_IF->lbm_cdr(list);
	}

	uint32_t bg = colors[0];
	bool light = (bg >> 16 & 255) * 3 + (bg >> 8 & 255) * 6 + (bg & 255) >= 1280;
	v->text = to_rgb565(light ? 0x182432 : 0xf0f6fa);
	v->background = to_rgb565(bg);
	v->outline = to_rgb565(colors[1]);
	v->roads[ROAD_LARGE] = to_rgb565(colors[2]);
	v->roads[ROAD_SMALL] = to_rgb565(colors[3]);
	v->roads[ROAD_MOTORWAY] = to_rgb565(colors[4]);
	v->roads[ROAD_CYCLEWAY] = to_rgb565(colors[5]);
	v->roads[ROAD_FOOTPATH] = to_rgb565(colors[6]);
	v->roads[ROAD_TRACK] = to_rgb565(colors[7]);
	v->roads[ROAD_STAIRS] = to_rgb565(colors[8]);
	v->water = to_rgb565(colors[9]);
	return true;
}

// How far apart two latitudes a and b are on the map, in meters, from
//   atanh(sin(b)) - atanh(sin(a)) = 2 * atanh(u), u = sin((b - a) / 2) / cos((a + b) / 2)
// which keeps the digits of small steps. The functions of the C library have tables that do not work in native
// libraries, so these are the series. The cosine is the sine from the pole, where it is small.
static float mercator_step(float from, float degrees) {
	const float to_rad = PI / 180;
	float half = degrees / 2 * to_rad;
	float pole = (90 - from - degrees / 2) * to_rad;
	float p2 = pole * pole;
	float cosine = pole * (1 - p2 / 6 * (1 - p2 / 20 * (1 - p2 / 42 * (1 - p2 / 72 * (1 - p2 / 110 * (1 - p2 / 156))))));
	float u = half * (1 - half * half / 6) / cosine;
	return 2 * EARTH_RADIUS * u * (1 + u * u / 3 + u * u * u * u / 5);
}

// The position on the map in 1/64 meters, from 1e-7 degrees. Float has too few digits for it, and double would make the
// library twice as large. So it goes in steps of a degree, which are exact enough with float.
static point_t project(int32_t lat, int32_t lon) {
	const int32_t degree = 10000000;
	point_t p = {0, 0};

	// EARTH_RADIUS * PI / 180 / 1e7 * 64 * 2^32
	p.x = (int64_t)lon * 3059926866u >> 32;

	int32_t north = lat < 0 ? -lat : lat;
	int whole = north / degree;
	for (int i = 0; i < whole; i++) {
		p.y += round_to_int(64 * mercator_step(i, 1));
	}
	p.y += round_to_int(64 * mercator_step(whole, (north - whole * degree) * 1e-7f));
	p.y = lat < 0 ? -p.y : p.y;
	return p;
}

// (ext-map-render img lat lon zoom colors) -> t when it starts to draw, with lat and lon in 1e-7 degrees. The image only
// gives the size, ext-map-ready writes to it. Colors: background outline large small motorway cycle-path footpath track stairs water, as 0xRRGGBB.
static lbm_value ext_render(lbm_value *args, lbm_uint count) {
	map_t *m = ARG;
	view_t v;
	if (count != 5 || !decode_image(args[0], &v.width, &v.height) || !VESC_IF->lbm_is_number(args[1]) ||
			!VESC_IF->lbm_is_number(args[2]) || !VESC_IF->lbm_is_number(args[3]) || !decode_colors(args[4], &v)) {
		VESC_IF->lbm_set_error_reason("Expected an rgb565 image, latitude, longitude, zoom and a list of 10 colors");
		return VESC_IF->lbm_enc_sym_terror;
	}

	int32_t lat = VESC_IF->lbm_dec_as_i32(args[1]);
	int32_t lon = VESC_IF->lbm_dec_as_i32(args[2]);
	v.zoom = VESC_IF->lbm_dec_as_i32(args[3]);
	if (lat < -MAX_LATITUDE || lat > MAX_LATITUDE || lon < -MAX_LONGITUDE || lon > MAX_LONGITUDE ||
			v.zoom < 14 || v.zoom > 18) {
		VESC_IF->lbm_set_error_reason("Invalid map center or zoom");
		return VESC_IF->lbm_enc_sym_eerror;
	}

	uint32_t pixels = v.width * v.height;
	uint32_t image_size = pixels * 2, mask_size = (pixels + 7) / 8;
	if (m->render_state == RENDER_BUSY || !m->file ||
			image_size + mask_size + m->cell_num * sizeof(cell_entry_t) > m->memory_size) {
		return VESC_IF->lbm_enc_sym_nil;
	}

	point_t center = project(lat, lon);
	v.cx = center.x >> 6;
	v.cy = center.y >> 6;
	v.scale = (256 << v.zoom) / (2 * PI * EARTH_RADIUS);
	v.middle_x = v.width / 2.0f - (center.x & 63) / 64.0f * v.scale;
	v.middle_y = v.height / 2.0f + (center.y & 63) / 64.0f * v.scale;
	int half_w = (int)((v.width / 2 + 8) / v.scale);
	int half_h = (int)((v.height / 2 + 8) / v.scale);
	v.left = v.cx - half_w;
	v.right = v.cx + half_w;
	v.bottom = v.cy - half_h;
	v.top = v.cy + half_h;
	m->view = v;
	m->image = (uint16_t*)(m->memory + m->memory_size - image_size);
	m->water_mask = (uint8_t*)m->image - mask_size;

	// A larger image than before can be where cells are
	while (m->cached_num > 0 && m->cached[m->cached_num - 1].data + m->cached[m->cached_num - 1].size > m->water_mask) {
		m->cached_num--;
	}

	__sync_synchronize();
	m->render_state = RENDER_BUSY;
	VESC_IF->sem_signal(m->start);
	return VESC_IF->lbm_enc_sym_true;
}

// (ext-map-ready img) -> 1 when the map was drawn and is in img now, 0 when it is not done and -1 when it failed
static lbm_value ext_ready(lbm_value *args, lbm_uint count) {
	map_t *m = ARG;
	int width, height;
	uint8_t *pixels = count == 1 ? decode_image(args[0], &width, &height) : NULL;
	if (!pixels) {
		return VESC_IF->lbm_enc_sym_terror;
	}

	int state = m->render_state;
	if (state == RENDER_BUSY || state == RENDER_IDLE) {
		return VESC_IF->lbm_enc_i(0);
	}

	__sync_synchronize();
	m->render_state = RENDER_IDLE;
	if (state == RENDER_FAILED || width != m->view.width || height != m->view.height) {
		return VESC_IF->lbm_enc_i(-1);
	}
	memcpy(pixels, m->image, width * height * 2);
	return VESC_IF->lbm_enc_i(1);
}

static void stop(void *arg) {
	map_t *m = arg;
	if (m->thread) {
		VESC_IF->request_terminate(m->thread);
	}
	close_map(m);
	if (m->start) {
		VESC_IF->free(m->start);
	}
	VESC_IF->free(m->memory);
	VESC_IF->free(m);
}

// (ext-map-init bytes font) -> t. Takes the memory for all that the map needs, so call it at the start of the script.
// The font is used where it is, so it has to be an imported file, which stays in place.
static lbm_value ext_init(lbm_value *args, lbm_uint count) {
	map_t *m = ARG;
	if (count != 2 || !VESC_IF->lbm_is_number(args[0]) || !VESC_IF->lbm_is_byte_array(args[1]) || m->memory) {
		return VESC_IF->lbm_enc_sym_eerror;
	}

	lbm_array_header_t *font = (lbm_array_header_t*)VESC_IF->lbm_car(args[1]);
	if (!read_font(&m->font, (const uint8_t*)font->data, font->size)) {
		VESC_IF->lbm_set_error_reason("The font has to be from ttf-prepare, with indexed4");
		return VESC_IF->lbm_enc_sym_eerror;
	}

	uint32_t size = VESC_IF->lbm_dec_as_u32(args[0]) & ~3u;
	m->memory = VESC_IF->malloc(size);
	if (!m->memory) {
		return VESC_IF->lbm_enc_sym_merror;
	}
	m->memory_size = size;
	return VESC_IF->lbm_enc_sym_true;
}

INIT_FUN(lib_info *info) {
	INIT_START

	if (!VESC_IF->file_open) {
		VESC_IF->printf("The map needs a newer firmware");
		return false;
	}

	map_t *m = VESC_IF->malloc(sizeof(map_t));
	if (!m) {
		return false;
	}
	memset(m, 0, sizeof(map_t));
	info->arg = m;
	info->stop_fun = stop;

	m->start = VESC_IF->sem_create();
	if (m->start) {
		m->thread = VESC_IF->spawn(render_thread, 8192, "map", m);
	}
	if (!m->thread) {
		return false;
	}

	VESC_IF->lbm_add_extension("ext-map-init", ext_init);
	VESC_IF->lbm_add_extension("ext-map-open", ext_open);
	VESC_IF->lbm_add_extension("ext-map-close", ext_close);
	VESC_IF->lbm_add_extension("ext-map-render", ext_render);
	VESC_IF->lbm_add_extension("ext-map-ready", ext_ready);
	return true;
}
