VESC_TOOL ?= vesc_tool

all: dash35s-v2.vescpkg

dash35s-v2.vescpkg: pkgdesc.qml ui.qml icon.svg icon_light.svg main.lisp config.lisp $(wildcard lib/*.lisp views/*.lbm assets/*.bin font/*.bin) README_Disp-gen.md version.lisp
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml --testPkgDesc 'custom:test' --testPkgDesc 'custom:Dash35S' --testPkgDesc 'vesc:test'

VERSION=$(shell tr -d '\r\n' < version)

README_Disp-gen.md: README_Disp.md version
	tr -d '\r' < $< > $@
	echo "" >> $@
	echo "### Build Info" >> $@
	echo "" >> $@
	echo "- Version: ${VERSION}" >> $@
	echo "- Build Date: `date --rfc-3339=seconds`" >> $@
	echo "- Git Commit: #`git rev-parse --short HEAD`" >> $@

version.lisp: version.lisp.in version
	tr -d '\r' < version.lisp.in | sed "s/{{VERSION}}/${VERSION}/g" > version.lisp

clean:
	rm -f dash35s-v2.vescpkg
	rm -f README_Disp-gen.md
	rm -f version.lisp

.PHONY: all clean
