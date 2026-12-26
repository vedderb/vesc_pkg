PKGS = balance blacktip_dpv refloat tnt vbms32 vbms32_micro
PKGS += lib_files lib_interpolation lib_nau7802 lib_pn532
PKGS += lib_ws2812 logui lib_code_server lib_midi lib_disp_ui
PKGS += vdisp lib_tca9535 vbms_harmony32 vbms_harmony16
PKGS += dash35b vl_bike_39p lib_bq27441 boosted_doctor dash16
PKGS += lib_tca9534 UnleashedCreativityLights wheelie_limiter wheel-e
PKGS += mt6701_config mtpa_sweep dash_esc vesc_scooter_support lib_esp_led_strip vl_link_status
PKGS += scooter_dashboard_support vesc_x3_bridge legacy_dc_dpv
PKGS += dash_vdisp slcan_adapter swd_prog standstill_sat

TEST_PKGS = blacktip_dpv

# Packages with a CMakeLists.txt are built with CMake, see README.md
CMAKE_PKGS = $(patsubst %/CMakeLists.txt,%,$(wildcard $(PKGS:=/CMakeLists.txt)))

all: vesc_pkg_all.rcc

vesc_pkg_all.rcc: $(PKGS)
	rcc -binary res_all.qrc -o vesc_pkg_all.rcc

test: $(TEST_PKGS)

clean: $(PKGS)

$(filter-out $(CMAKE_PKGS),$(PKGS)):
	$(MAKE) -C $@ $(MAKECMDGOALS)

$(CMAKE_PKGS):
ifneq ($(filter clean,$(MAKECMDGOALS)),)
	rm -rf $@/build
endif
ifneq ($(MAKECMDGOALS),clean)
	cmake -S $@ --preset package $(if $(VESC_TOOL),-DVESC_TOOL="$(VESC_TOOL)")
	+cmake --build $@/build
endif

.PHONY: all clean test $(PKGS)
