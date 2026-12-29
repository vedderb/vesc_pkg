VESC_TOOL ?= vesc_tool

all: jfbms32.vescpkg

jfbms32.vescpkg: pkgdesc.qml README.md ui.qml jfbms32.lisp
	$(VESC_TOOL) --buildPkgFromDesc pkgdesc.qml --testPkgDesc 'custom:jfbms32v1' --testPkgDesc 'custom:jfbms32v2' --testPkgDesc 'custom:vbms32' --testPkgDesc 'vesc:jfbms32v1'


VERSION=`cat version`

README.md: README-in.md version
	cp $< $@
	echo "" >> $@
	echo "### Build Info" >> $@
	echo "- Version: ${VERSION}" >> $@
	echo "- Build Date: `date --rfc-3339=seconds`" >> $@
	echo "- Git Commit: #`git rev-parse --short HEAD`" >> $@

ui.qml: ui.qml.in version jfbms32.jpg
	base64 -w 0 jfbms32.jpg | awk 'NR == FNR {img = $$0; next} {sub(/@IMAGE@/, img)} 1' - ui.qml.in | sed -e "s/@VERSION@/${VERSION}/" -e "s/@BUILD_DATE@/`date -u +%Y-%m-%dT%H:%M:%SZ`/" -e "s/@GIT_COMMIT@/`git rev-parse --short HEAD`/" > $@

clean:
	rm -f jfbms32.vescpkg README.md ui.qml

.PHONY: all clean
