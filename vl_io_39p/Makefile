VESC_TOOL ?= vesc_tool

all: vl_io_39p.vescpkg

vl_io_39p.vescpkg: pkgdesc.qml README.md code.lbm io_39p_esp.lbm
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml --testPkgDesc 'vesc:maxim 120' --testPkgDesc 'vesc:pronto' --testPkgDesc 'custom:str365 io'

clean:
	rm -f vl_io_39p.vescpkg

.PHONY: all clean
