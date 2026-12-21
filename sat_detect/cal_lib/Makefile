TARGET = cal_lib

MD = ../../c_libs/motor_detect
SOURCES = code.c $(MD)/raw_drive.c $(MD)/hfi_calibration.c $(MD)/hfi_saturation.c $(MD)/foc_flux_calibration.c \
	$(MD)/sat_model.c $(MD)/lib_math.c

# The firmware builds the estimator without contraction of multiply-add, and
# sqrtf becomes an instruction without errno. Every package builds the shared
# sources with these flags, as their objects are kept next to them.
USE_OPT = -O2 -ffp-contract=off -fno-math-errno -include $(MD)/hidden.h -I$(MD)

VESC_C_LIB_PATH=../../c_libs/
include $(VESC_C_LIB_PATH)rules.mk
