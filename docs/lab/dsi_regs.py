#!/usr/bin/env python3
"""Read the live MTK DSI host registers for the active video-mode stream (read-only, /dev/mem).

Purpose: settle from the machine which transport the panel is actually being driven with
- the values the regmap holds, not what the driver intended - and compare them with what
mtk_dsi.c computes from the mode in use (mtk_dsi_config_vdo_timing_per_frame_lp, which is
the path mt8188 takes because its driver_data sets support_per_frame_lp).

Expected for our current load (1200x2000, hfront=40 hsync=8 hback=28, RGB888, 4 lanes,
vdo_mode=1 = VIDEO|BURST, no non-continuous clock):

    MODE_CTRL 0x14 == 3 (BURST)            TXRX 0x18 LANE_NUM = 0xF, HSTX_CKLP_EN clear
    PSCTRL   0x1c == PS_WC 3600 | PS_SEL 3 (PACKED_PS_24BIT_RGB888)
    HSA_WC   0x50 == hsync_len*3 - 4        = 20
    HBP_WC   0x54 == (hback+hsync)*3 - 10   = 98
    HFP_WC   0x58 == hfront*3 - 18 (burst)  = 102
    HSTX_CKL_WC 0x64 == (min+max)/2 in bits 15:2
    VSA/VBP/VFP/VACT 0x20..0x2c == 1 / 27 / 200 / 2000
    SIZE_CON 0x38 == width 1200 | height 2000

usage: dsi_regs.py [base]   (base defaults to 0x1c008000, the disp_dsi0 node)
"""
import mmap, os, struct, sys

BASE = int(sys.argv[1], 0) if len(sys.argv) > 1 else 0x1c008000

REGS = [
    (0x00, 'DSI_START'),
    (0x08, 'DSI_INTEN'),
    (0x0c, 'DSI_INTSTA'),
    (0x10, 'DSI_CON_CTRL'),
    (0x14, 'DSI_MODE_CTRL'),
    (0x18, 'DSI_TXRX_CTRL'),
    (0x1c, 'DSI_PSCTRL'),
    (0x20, 'DSI_VSA_NL'),
    (0x24, 'DSI_VBP_NL'),
    (0x28, 'DSI_VFP_NL'),
    (0x2c, 'DSI_VACT_NL'),
    (0x38, 'DSI_SIZE_CON'),
    (0x50, 'DSI_HSA_WC'),
    (0x54, 'DSI_HBP_WC'),
    (0x58, 'DSI_HFP_WC'),
    (0x60, 'DSI_CMDQ_SIZE'),
    (0x64, 'DSI_HSTX_CKL_WC'),
    (0x104, 'DSI_PHY_LCCON'),
    (0x108, 'DSI_PHY_LD0CON'),
    (0x110, 'DSI_PHY_TIMECON0'),
    (0x114, 'DSI_PHY_TIMECON1'),
    (0x118, 'DSI_PHY_TIMECON2'),
    (0x11c, 'DSI_PHY_TIMECON3'),
]


def main():
    fd = os.open('/dev/mem', os.O_RDONLY | os.O_SYNC)
    m = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ, offset=BASE)
    print('DSI host registers @ %#x' % BASE)
    val = {}
    for off, name in REGS:
        v = struct.unpack_from('<I', m, off)[0]
        val[name] = v
        print('  %-20s +%#05x = %#010x' % (name, off, v))

    mode = val['DSI_MODE_CTRL'] & 3
    print('\ninterpretation')
    print('  mode control        %d (%s)' % (mode, {0: 'CMD', 1: 'SYNC_PULSE',
                                                   2: 'SYNC_EVENT', 3: 'BURST'}.get(mode, '?')))
    txrx = val['DSI_TXRX_CTRL']
    lanes = bin((txrx >> 2) & 0xF).count('1')
    print('  lanes enabled       %d   HSTX_CKLP_EN(continuous-clock-off) %d   DIS_EOT %d'
          % (lanes, (txrx >> 16) & 1, (txrx >> 6) & 1))
    ps = val['DSI_PSCTRL']
    print('  PS_WC               %d bytes   PS_SEL %d (%s)'
          % (ps & 0x3fff, (ps >> 16) & 3,
             {0: 'RGB565', 1: 'RGB666 packed', 2: 'RGB666 loosely', 3: 'RGB888 packed'}
             .get((ps >> 16) & 3, '?')))
    hsa, hbp, hfp = val['DSI_HSA_WC'], val['DSI_HBP_WC'], val['DSI_HFP_WC']
    print('  line bytes          HSA %d + HBP %d + active %d + HFP %d = %d'
          % (hsa, hbp, ps & 0x3fff, hfp & 0xffff, hsa + hbp + (ps & 0x3fff) + (hfp & 0xffff)))
    print('  HFP HS_EN %d  HFP_HS_VB_PS_WC %d' % ((hfp >> 31) & 1, (hfp >> 16) & 0x7fff))
    print('  HSTX_CKL_WC         %d' % ((val['DSI_HSTX_CKL_WC'] & 0x3ffc) >> 2))
    print('  PHY LCCON %#x LD0CON %#x' % (val['DSI_PHY_LCCON'], val['DSI_PHY_LD0CON']))
    t0, t1, t2, t3 = (val['DSI_PHY_TIMECON0'], val['DSI_PHY_TIMECON1'],
                      val['DSI_PHY_TIMECON2'], val['DSI_PHY_TIMECON3'])
    print('  PHY timing          lpx %d hs_prep %d hs_zero %d hs_trail %d'
          % (t0 & 0xff, (t0 >> 8) & 0xff, (t0 >> 16) & 0xff, (t0 >> 24) & 0xff))
    print('                      ta_go %d ta_sure %d ta_get %d da_hs_exit %d'
          % (t1 & 0xff, (t1 >> 8) & 0xff, (t1 >> 16) & 0xff, (t1 >> 24) & 0xff))
    print('                      cont_det %d da_hs_sync %d clk_zero %d clk_trail %d'
          % (t2 & 0xff, (t2 >> 8) & 0xff, (t2 >> 16) & 0xff, (t2 >> 24) & 0xff))
    print('                      clk_hs_prep %d clk_hs_post %d clk_hs_exit %d'
          % (t3 & 0xff, (t3 >> 8) & 0xff, (t3 >> 16) & 0xff))
    print('  vsa %d vbp %d vfp %d vactive %d'
          % (val['DSI_VSA_NL'] & 0x7fff, val['DSI_VBP_NL'] & 0x7fff,
             val['DSI_VFP_NL'] & 0x7fff, val['DSI_VACT_NL'] & 0x7fff))
    sz = val['DSI_SIZE_CON']
    print('  size_con            width %d height %d' % (sz & 0x7fff, (sz >> 16) & 0x7fff))
    m.close()
    os.close(fd)
    return 0


sys.exit(main())
