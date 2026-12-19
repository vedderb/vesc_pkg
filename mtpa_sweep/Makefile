VESC_TOOL ?= vesc_tool

all: mtpa_sweep.vescpkg

mtpa_sweep.vescpkg: mtpa_lib
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml

mtpa_lib:
	$(MAKE) -C $@

clean:
	rm -f mtpa_sweep.vescpkg
	$(MAKE) -C mtpa_lib clean

.PHONY: all clean mtpa_lib
