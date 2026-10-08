# In-tree vgem built as an OOT module so the tablet gets a DRM render node
# without CONFIG_DRM_VGEM=y / a kernel rebuild. DRIVER_RENDER is set in vgem_drv.c.
vgem-y := vgem_drv.o vgem_fence.o
obj-m += vgem.o
