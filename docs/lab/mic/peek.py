import mmap,os,struct,sys
a=int(sys.argv[1],16); n=int(sys.argv[2]) if len(sys.argv)>2 else 1
f=os.open("/dev/mem",os.O_RDONLY|os.O_SYNC); pg=a&~0xfff
m=mmap.mmap(f,0x1000,mmap.MAP_SHARED,mmap.PROT_READ,offset=pg)
for i in range(n):
    o=(a-pg)+4*i; print("0x%08x = 0x%08x"%(a+4*i,struct.unpack("<I",m[o:o+4])[0]))
