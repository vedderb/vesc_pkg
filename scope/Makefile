VESC_TOOL ?= vesc_tool

all: scope.vescpkg

scope.vescpkg: scope_lib
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml

scope_lib:
	$(MAKE) -C $@

clean:
	rm -f scope.vescpkg
	$(MAKE) -C scope_lib clean

.PHONY: all clean scope_lib
