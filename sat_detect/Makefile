VESC_TOOL ?= vesc_tool

all: sat_detect.vescpkg

sat_detect.vescpkg: cal_lib
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml

cal_lib:
	$(MAKE) -C $@

clean:
	rm -f sat_detect.vescpkg
	$(MAKE) -C cal_lib clean

.PHONY: all clean cal_lib
