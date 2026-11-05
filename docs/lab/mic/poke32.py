import mmap,os,struct,sys
a=int(sys.argv[1],16); v=int(sys.argv[2],16)
f=os.open("/dev/mem",os.O_RDWR|os.O_SYNC); pg=a&~0xfff
m=mmap.mmap(f,0x1000,mmap.MAP_SHARED,mmap.PROT_READ|mmap.PROT_WRITE,offset=pg); o=a-pg
old=struct.unpack("<I",m[o:o+4])[0]; m[o:o+4]=struct.pack("<I",v); print("0x%08x: 0x%08x -> 0x%08x"%(a,old,struct.unpack("<I",m[o:o+4])[0]))
