VESC_TOOL ?= vesc_tool

all: sampled_data.vescpkg

sampled_data.vescpkg: sample_lib
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml

sample_lib:
	$(MAKE) -C $@

clean:
	rm -f sampled_data.vescpkg
	$(MAKE) -C sample_lib clean

.PHONY: all clean sample_lib
