# Kernel #22

#21 (`../kernel-21/`, same tree patch `k21-tree-vs-v7.2.3.patch`) plus netfilter, so ufw,
nftables and iptables-nft work (`iptables: Failed to initialize nft: Protocol not supported` on #21,
where `CONFIG_NETFILTER` was off and ufw.service failed every boot).

- `netfilter.fragment`: every NETFILTER/NF_/NFT_/IP_NF_/IP6_NF_/IP_SET/BRIDGE_NF option from Arch
  Linux ARM's own linux-aarch64 7.2.9 config (extracted with scripts/extract-ikconfig), plus
  `CONFIG_LOCALVERSION="-sunstone22"`. Six options did not apply (their BPF/OVS/XFRM/IPVS
  prerequisites are off): NETFILTER_BPF_LINK, NF_CONNTRACK_OVS, NF_NAT_OVS, NFT_XFRM,
  NETFILTER_XT_MATCH_IPVS, NETFILTER_XT_MATCH_POLICY. Other side effects of olddefconfig:
  IP_ROUTE_CLASSID, NET_CRC32C, SOCK_CGROUP_DATA, SYN_COOKIES, TEXTSEARCH(+BM/FSM/KMP).
- `k22.config` = k21.config + the fragment, olddefconfig, + `CONFIG_INPUT_UINPUT=m` (2026-10-09,
  added after the first build as a module only: virtual input devices for touch testing, ydotool;
  install `drivers/input/misc/uinput.ko` + depmod, the Image is unchanged).

`CONFIG_NETFILTER` changes core networking structs, so #22's modules cannot share #19/#21's
`/lib/modules/7.2.3-dirty`: the release is `7.2.3-sunstone22-dirty`, its own module tree, and
#19/#21 stay bootable with theirs.

Build (tree at ~/AI/_k20/src = v7.2.3 + the k21 patch):

    cp k22.config ../build22/.config
    make O=../build22 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) Image modules
    make O=../build22 ... INSTALL_MOD_PATH=STAGE INSTALL_MOD_STRIP=1 modules_install
    # out-of-tree, into extra/: panel_sunstone, sunstone_battery
    make -C ../build22 M=linux/sunstone-mods/<mod> ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules

Install: copy STAGE/lib/modules/7.2.3-sunstone22-dirty (54 MB) to the tablet, `depmod -a`.
Image sha256 `d13c9131…` (gzip -9n `75812d66…`). Boot image v2-X = v2-W with this kernel.
