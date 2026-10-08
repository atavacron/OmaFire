# Out-of-tree build against kernel A (the 7.2.3-dirty build in linux/build).
#
#   make -C linux/build M=$PWD \
#        ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
#
# The device's kernel has CONFIG_MODVERSIONS unset, so only vermagic has to match
# (7.2.3-dirty SMP preempt mod_unload aarch64) — verify with `modinfo <ko> | grep vermagic`.
obj-m += panel_pwr_nt36523b.o
