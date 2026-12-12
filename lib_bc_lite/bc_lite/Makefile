TARGET = bc_lite

SOURCES = code.c

# The compiler itself is LispBM's src/extensions/bc_lite_extensions.c
LISPBM ?= ../../../lispBM
USE_OPT = -I$(LISPBM)/include -I$(LISPBM)/src/extensions

VESC_C_LIB_PATH=../../c_libs/
include $(VESC_C_LIB_PATH)rules.mk
