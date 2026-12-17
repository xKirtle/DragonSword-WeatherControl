# Find UHT native registration pairs {const char* name, FNativeFuncPtr fn} for the given function names.
import sys, struct, pefile, re
exe = sys.argv[1]; names = sys.argv[2:]
pe = pefile.PE(exe, fast_load=True); base = pe.OPTIONAL_HEADER.ImageBase
data = open(exe, 'rb').read()
def va_of(off):
    for s in pe.sections:
        if s.PointerToRawData <= off < s.PointerToRawData + s.SizeOfRawData:
            return base + s.VirtualAddress + off - s.PointerToRawData
rdata = [s for s in pe.sections if s.Name.rstrip(b'\0') in (b'.rdata', b'.data')]
for n in names:
    for m in re.finditer(re.escape(n.encode()) + b'\0', data):
        if m.start() > 0 and data[m.start()-1] != 0: continue
        sva = va_of(m.start())
        if sva is None: continue
        needle = struct.pack('<Q', sva)
        for s in rdata:
            blob = data[s.PointerToRawData:s.PointerToRawData + s.SizeOfRawData]
            i = blob.find(needle)
            while i != -1:
                fn = struct.unpack_from('<Q', blob, i + 8)[0]
                print(f"{n}: string {sva:#x}, pair at {base + s.VirtualAddress + i:#x}, next qword {fn:#x}")
                i = blob.find(needle, i + 1)
