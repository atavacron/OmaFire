# Out-of-tree panfrost shim for the Amazon sunstone (MT8188JV/A) OEM
# device tree. Adds the vendor's mali compatibles so the builtin-named
# "panfrost" driver's code binds the GPU node (registered as a separate
# "panfrost-sunstone" platform driver to avoid the name clash with the
# builtin panfrost registration).
#
#   make -C linux/build M=$PWD \
#        ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
#
# Object list mirrors upstream drivers/gpu/drm/panfrost/Makefile.
panfrost_sunstone-y := \
	panfrost_drv.o \
	panfrost_device.o \
	panfrost_devfreq.o \
	panfrost_gem.o \
	panfrost_gem_shrinker.o \
	panfrost_gpu.o \
	panfrost_job.o \
	panfrost_mmu.o \
	panfrost_perfcnt.o \
	panfrost_dump.o

obj-m += panfrost_sunstone.o
