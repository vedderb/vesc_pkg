VESC_TOOL ?= vesc_tool

# One binary per chip, as native libs only run on the chip they were built for.
ESP_TARGETS = esp32c3 esp32c6 esp32s3 esp32p4

all: swd_prog.vescpkg swd_prog_express.vescpkg

swd_prog.vescpkg: bm
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml --testPkgDesc 'vesc:test'

swd_prog_express.vescpkg: esp
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc_express.qml --testPkgDesc 'custom:Devkit C3'

bm:
	$(MAKE) -C $@

# Objects are not target-suffixed, so they are removed between targets.
esp:
	for t in $(ESP_TARGETS); do \
		rm -f bm/*.o bm/*.d bm/target/*.o bm/target/*.d; \
		$(MAKE) -C bm ESP_TARGET=$$t || exit 1; \
	done
	rm -f bm/*.o bm/*.d bm/target/*.o bm/target/*.d

clean:
	rm -f swd_prog.vescpkg swd_prog_express.vescpkg
	$(MAKE) -C bm clean
	for t in $(ESP_TARGETS); do \
		$(MAKE) -C bm ESP_TARGET=$$t clean; \
	done

.PHONY: all clean bm esp
