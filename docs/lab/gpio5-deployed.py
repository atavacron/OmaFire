import os,struct,fcntl,glob,time,sys
I=lambda d,t,n,s:(d<<30)|(s<<16)|(t<<8)|n
L=int(sys.argv[1])
fd=os.open('/dev/gpiochip0',os.O_RDWR)
b=bytearray(592)
struct.pack_into('I',b,0,5)
b[256:262]=b'hermes'
struct.pack_into('Q',b,288,8)
struct.pack_into('I',b,560,1)
fcntl.ioctl(fd,I(3,0xB4,7,592),b)
h=struct.unpack_from('i',b,588)[0]
print('line5 handle fd',h)
v=bytearray(16)
struct.pack_into('QQ',v,0,L,1)
fcntl.ioctl(h,I(1,0xB4,15,16),v)
print('GPIO5 raw level =',L)
try:
 f=open('/sys/bus/i2c/drivers/i2c_hid_of/bind','w');f.write('0-0001');f.close();print('bind: ACCEPTED')
except Exception as e:
 print('bind: FAILED',type(e).__name__,e)
time.sleep(0.6)
print('input:',sorted(glob.glob('/dev/input/*')) or 'NONE')
print('hid  :',sorted(glob.glob('/sys/bus/hid/devices/*')) or 'NONE')
os.system('dmesg | tail -12')
