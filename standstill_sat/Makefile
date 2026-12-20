VESC_TOOL ?= vesc_tool

all: standstill_sat.vescpkg

standstill_sat.vescpkg: sat_lib
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml

sat_lib:
	$(MAKE) -C $@

clean:
	rm -f standstill_sat.vescpkg
	$(MAKE) -C sat_lib clean

.PHONY: all clean sat_lib
