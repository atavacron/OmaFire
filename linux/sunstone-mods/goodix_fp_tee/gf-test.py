#!/usr/bin/python3
# gf-test.py [SECONDS]: power the Goodix sensor through /dev/goodix_fp (goodix_fp_tee), reset it,
# and report interrupts (sysfs irq_count); with SECONDS, keep it powered and log every event.
import fcntl, os, select, sys, time
IO = lambda n: (0x67 << 8) | n
RESET, EN_IRQ, DIS_IRQ, EN_PWR, DIS_PWR = IO(2), IO(3), IO(4), IO(7), IO(8)
S = "/sys/class/misc/goodix_fp/device/"
def st(): return open(S + "state").read().strip() + " irq_count=" + open(S + "irq_count").read().strip()
fd = os.open("/dev/goodix_fp", os.O_RDONLY | os.O_NONBLOCK)
print("start      ", st())
fcntl.ioctl(fd, EN_IRQ); print("irq on     ", st())
fcntl.ioctl(fd, EN_PWR); print("power on   ", st())
time.sleep(0.2); print("after 200ms", st())
fcntl.ioctl(fd, RESET); print("reset done ", st())
r, _, _ = select.select([fd], [], [], 2.0)
print("poll:", "readable" if r else "timeout", st())
if r: print("read:", os.read(fd, 16))
if len(sys.argv) > 1:
    print("waiting %ss for touches on the power key..." % sys.argv[1]); t = time.time()
    while time.time() - t < float(sys.argv[1]):
        r, _, _ = select.select([fd], [], [], 1.0)
        if r: os.read(fd, 16); print("  event", st())
fcntl.ioctl(fd, DIS_PWR); print("power off  ", st())
os.close(fd)
