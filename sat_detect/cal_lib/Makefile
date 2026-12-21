TARGET = cal_lib

SOURCES = code.c hfi_calibration.c hfi_saturation.c foc_flux_calibration.c sat_model.c lib_math.c

# The firmware builds the estimator without contraction of multiply-add, and
# sqrtf becomes an instruction without errno.
USE_OPT = -O2 -ffp-contract=off -fno-math-errno -include hidden.h -I.

VESC_C_LIB_PATH=../../c_libs/
include $(VESC_C_LIB_PATH)rules.mk
