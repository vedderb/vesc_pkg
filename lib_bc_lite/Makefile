VESC_TOOL ?= vesc_tool

all: bc_lite.vescpkg

bc_lite.vescpkg: bc_lite
	$(VESC_TOOL) --buildPkg "bc_lite.vescpkg:bc_lite.lisp::0:README.md:Bytecode Lite"

bc_lite:
	$(MAKE) -C $@

clean:
	rm -f bc_lite.vescpkg
	$(MAKE) -C bc_lite clean

.PHONY: all clean bc_lite
