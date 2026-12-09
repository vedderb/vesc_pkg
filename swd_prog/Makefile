VESC_TOOL ?= vesc_tool

all: swd_prog.vescpkg

swd_prog.vescpkg: bm
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml --testPkgDesc 'vesc:test'

bm:
	$(MAKE) -C $@

clean:
	rm -f swd_prog.vescpkg
	$(MAKE) -C bm clean

.PHONY: all clean bm
