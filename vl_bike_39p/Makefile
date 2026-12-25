VESC_TOOL ?= vesc_tool

LIB_IO = ../lib_io_39p/io_39p.vescpkg
LIB_CODE_SERVER = ../lib_code_server/code_server.vescpkg

all: vl_bike_39p.vescpkg

vl_bike_39p.vescpkg: pkgdesc.qml README.md code.lbm ui.qml $(LIB_IO) $(LIB_CODE_SERVER)
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml --testPkgDesc 'custom:vbms16:harmony' --testPkgDesc 'vesc:maxim 120' --testPkgDesc 'vesc:pronto' --testPkgDesc 'custom:str365 io'

# The script imports the libraries from there
$(LIB_IO): ../lib_io_39p/io_39p.lisp ../lib_io_39p/README.md
	$(MAKE) -C ../lib_io_39p

$(LIB_CODE_SERVER): ../lib_code_server/code_server.lisp ../lib_code_server/README.md
	$(MAKE) -B -C ../lib_code_server

VERSION=`cat version`

README.md: README-in.md version
	cp $< $@
	echo "" >> $@
	echo "### Build Info" >> $@
	echo "- Version: ${VERSION}" >> $@
	echo "- Build Date: `date --rfc-3339=seconds`" >> $@
	echo "- Git Commit: #`git rev-parse --short HEAD`" >> $@

clean:
	rm -f vl_bike_39p.vescpkg README.md

.PHONY: all clean
