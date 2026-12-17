import sys, os, pefile, capstone
exe=sys.argv[1]; pe=pefile.PE(exe, fast_load=True); base=pe.OPTIONAL_HEADER.ImageBase
data=open(exe,'rb').read()
md=capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
def off(va):
    rva=va-base
    for s in pe.sections:
        if s.VirtualAddress<=rva<s.VirtualAddress+s.Misc_VirtualSize: return s.PointerToRawData+rva-s.VirtualAddress
for a in sys.argv[2:]:
    a=int(a,16); n=0; print(f"== {a:#x}")
    for i in md.disasm(data[off(a):off(a)+0x600], a):
        print(f"  {i.address:#x} {i.mnemonic} {i.op_str}"); n+=1
        if i.mnemonic in ('ret','int3') or n>=int(os.environ.get("N","90")): break
