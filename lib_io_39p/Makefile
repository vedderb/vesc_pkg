VESC_TOOL ?= vesc_tool

all: io_39p.vescpkg

io_39p.vescpkg: io_39p.lisp README.md
	$(VESC_TOOL) --buildPkg "io_39p.vescpkg:io_39p.lisp::0:README.md:IO 39P"

clean:
	rm -f io_39p.vescpkg

.PHONY: all clean
