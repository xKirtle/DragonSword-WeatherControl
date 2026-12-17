import sys, pefile
exe=sys.argv[1]; pe=pefile.PE(exe, fast_load=True); base=pe.OPTIONAL_HEADER.ImageBase; d=open(exe,'rb').read()
def off(va):
    rva=va-base
    for s in pe.sections:
        if s.VirtualAddress<=rva<s.VirtualAddress+s.Misc_VirtualSize: return s.PointerToRawData+rva-s.VirtualAddress
for a in sys.argv[2:]:
    o=off(int(a,16)); b=d[o:o+96]
    w=b.decode('utf-16le','replace').split('\0')[0]; n=b.split(b'\0')[0].decode('latin1')
    print(a, 'wide:', repr(w), '| ascii:', repr(n))
