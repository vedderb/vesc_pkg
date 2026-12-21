TARGET = sat_lib

MD = ../../c_libs/motor_detect
SOURCES = code.c $(MD)/raw_drive.c $(MD)/sat_model.c $(MD)/lib_math.c

# As in Saturation Detection, as the objects of the shared sources are kept
# next to them
USE_OPT = -O2 -ffp-contract=off -fno-math-errno -include $(MD)/hidden.h -I$(MD)

VESC_C_LIB_PATH=../../c_libs/
include $(VESC_C_LIB_PATH)rules.mk
