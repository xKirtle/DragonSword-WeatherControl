# disassemble the instructions leading up to (and including) each return address / crash address
import sys, pefile, capstone
exe=sys.argv[1]; pe=pefile.PE(exe, fast_load=True); base=pe.OPTIONAL_HEADER.ImageBase; d=open(exe,'rb').read()
md=capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
def off(va):
    rva=va-base
    for s in pe.sections:
        if s.VirtualAddress<=rva<s.VirtualAddress+s.Misc_VirtualSize: return s.PointerToRawData+rva-s.VirtualAddress
# function start from .pdata
pe.parse_data_directories(directories=[pefile.DIRECTORY_ENTRY['IMAGE_DIRECTORY_ENTRY_EXCEPTION']])
funcs=sorted((e.struct.BeginAddress, e.struct.EndAddress) for e in pe.DIRECTORY_ENTRY_EXCEPTION)
import bisect
starts=[f[0] for f in funcs]
for a in sys.argv[2:]:
    va=int(a,16); rva=va-base
    i=bisect.bisect_right(starts,rva)-1; fs,fe=funcs[i]
    print(f"== {va:#x}  (function {base+fs:#x}..{base+fe:#x}, +{rva-fs:#x})")
    ins=list(md.disasm(d[off(base+fs):off(base+fe)], base+fs))
    k=[j for j,x in enumerate(ins) if x.address>=va]
    k=k[0] if k else len(ins)-1
    for x in ins[max(0,k-14):k+2]:
        print(('>> ' if x.address==va else '   ')+f"{x.address:#x} {x.mnemonic} {x.op_str}")
