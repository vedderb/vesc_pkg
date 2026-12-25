VESC_TOOL ?= vesc_tool

TARGET = balance

SOURCES = balance.c conf/buffer.c conf/confparser.c conf/confxml.c

# Made from settings.xml by VESC Tool, not in git
CONF_GEN_FILES = conf/conf_default.h conf/confparser.h conf/confparser.c conf/confxml.h conf/confxml.c

ADD_TO_CLEAN = $(CONF_GEN_FILES)

VESC_C_LIB_PATH=../../c_libs/
include $(VESC_C_LIB_PATH)rules.mk

balance.c: conf/confparser.h conf/confxml.h

$(CONF_GEN_FILES) &: conf/settings.xml
	$(VESC_TOOL) --xmlConfToCode conf/settings.xml
