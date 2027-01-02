PKGS = balance blacktip_dpv refloat tnt vbms32 vbms32_micro
PKGS += lib_files lib_interpolation lib_nau7802 lib_pn532
PKGS += lib_ws2812 logui lib_code_server lib_midi lib_disp_ui
PKGS += vdisp lib_tca9535 vbms_harmony32 vbms_harmony16
PKGS += dash35b dash35s dash35s-v2 vl_bike_39p lib_bq27441 boosted_doctor dash16
PKGS += lib_tca9534 UnleashedCreativityLights wheelie_limiter wheel-e
PKGS += mt6701_config dash_esc vesc_scooter_support lib_esp_led_strip vl_link_status
PKGS += scooter_dashboard_support vesc_x3_bridge legacy_dc_dpv
PKGS += dash_vdisp slcan_adapter swd_prog standstill_sat sat_detect sampled_data scope
PKGS += vl_io_39p lib_io_39p

TEST_PKGS = blacktip_dpv

VESC_TOOL ?= vesc_tool

all: vesc_pkg_all.rcc

vesc_pkg_all.rcc: $(PKGS)
	rcc -binary res_all.qrc -o vesc_pkg_all.rcc

# Use the archive in VESC Tool on this computer, in place of the downloaded one
install: vesc_pkg_all.rcc
	$(VESC_TOOL) --installPackageArchive vesc_pkg_all.rcc

test: $(TEST_PKGS)

clean: $(PKGS)

$(PKGS):
	$(MAKE) -C $@ $(MAKECMDGOALS:install=all)

# It imports the libraries
vl_bike_39p: lib_io_39p lib_code_server

.PHONY: all install clean test $(PKGS)
