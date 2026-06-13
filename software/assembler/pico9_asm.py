#!/usr/bin/env python3
# pico9_asm.py
# PICO-9 assembler. Anthony Villalino, CSE 141L Sp26, Milestone 3.
#
# Two-pass: pass 1 collects labels and the .jlut directive, pass 2 emits
# 9-bit binary. Output files:
#   <name>_mach_code.txt   one 9-bit binary per line, suitable for $readmemb
#                          padded to 1024 lines with HALT-shaped NOPs.
#   <name>_jlut.txt        the 8-entry jump table, one 10-bit binary address
#                          per line, suitable for $readmemb into JLUT.sv.
#                          (JLUT.sv is now fixed hardware, like InstROM.sv;
#                          only this data file changes per program.)
#   <name>.lst             listing file: PC, machine code, source.
#
# Usage:
#   python3 pico9_asm.py program1.asm -n program1
#
# ISA reference (encoding mirrors Ctrl.sv, verified against the hardware).
#
#   R-type, mc[8]=0:  0 | aluop[1:0] | Rd[2:0] | Rs[2:0]
#     aluop 00 ADD (uses Cin, writes ZNCV)
#           01 SUB (uses Cin as !borrow, writes ZNCV)
#           10 AND (writes Z, N)
#           11 XOR (writes Z, N)
#
#   I-type, mc[8]=1:  1 | class[2:0] | payload[4:0]
#     class 000 LDI/LDH  | H[1] | imm[3:0]                   (R1 implicit dest)
#     class 001 MOV      | Rd[1:0] | Rs[2:0]                 (Rd: 00=R1..11=R4)
#     class 010 LD       | Rd[1:0] | Ra[2:0]                 (Rd: 00=R2..11=R5)
#     class 011 ST       | Rs[1:0] | Ra[2:0]                 (Rs: 00=R2..11=R5)
#     class 100 SHIFT    | shop[1:0] | Rd[2:0]               (LSL/LSR/ASR/ROR)
#     class 101 UNARY    | uop[1:0] | Rd[2:0]                (NOT/NEG/POPCNT/INC)
#     class 110 BR       | cond[1:0] | Jptr[2:0]             (BEQ/BNE/BLT/BCS)
#     class 111 JMP/CTL  | sub[1:0] | Jptr or x              (JMP/CLC/SEC/HALT)

import argparse, re, sys

# --- mappings ------------------------------------------------------------

REGS = {f"R{i}": i for i in range(8)}

# MOV: Rd encoding 00..11 -> R1..R4
MOV_DST = {"R1": 0b00, "R2": 0b01, "R3": 0b10, "R4": 0b11}
# LD/ST: encoding 00..11 -> R2..R5
LDST_R  = {"R2": 0b00, "R3": 0b01, "R4": 0b10, "R5": 0b11}

ALU_OP = {"ADD": 0b00, "SUB": 0b01, "AND": 0b10, "XOR": 0b11}
SHOP   = {"LSL": 0b00, "LSR": 0b01, "ASR": 0b10, "ROR": 0b11}
UOP    = {"NOT": 0b00, "NEG": 0b01, "POPCNT": 0b10, "INC": 0b11}
COND   = {"BEQ": 0b00, "BNE": 0b01, "BLT": 0b10, "BCS": 0b11}
CTL    = {"JMP": 0b00, "CLC": 0b01, "SEC": 0b10, "HALT": 0b11}

# --- helpers -------------------------------------------------------------

class AsmError(Exception):
    def __init__(self, ln, msg):
        super().__init__(f"line {ln}: {msg}")

def parse_imm(s, ln):
    s = s.strip()
    try:
        if s.startswith(("0x", "0X")): return int(s, 16)
        if s.startswith(("0b", "0B")): return int(s, 2)
        return int(s)
    except ValueError:
        raise AsmError(ln, f"bad immediate {s!r}")

def reg(name, ln):
    name = name.upper()
    if name not in REGS:
        raise AsmError(ln, f"unknown register {name!r}")
    return REGS[name]

def addr_ref(name, ln):
    m = re.fullmatch(r"\[(R[0-7])\]", name.upper())
    if not m:
        raise AsmError(ln, f"expected [Rn], got {name!r}")
    return REGS[m.group(1)]

def jslot(tok, ln):
    m = re.fullmatch(r"J([0-7])", tok.upper())
    if not m:
        raise AsmError(ln, f"expected J0..J7, got {tok!r}")
    return int(m.group(1))

# --- encoding ------------------------------------------------------------

def encode(mnem, args, ln):
    """Return 9-bit int."""
    M = mnem.upper()
    A = args

    # R-type ALU
    if M in ALU_OP:
        if len(A) != 2: raise AsmError(ln, f"{M} needs Rd, Rs")
        rd = reg(A[0], ln); rs = reg(A[1], ln)
        return (0 << 8) | (ALU_OP[M] << 6) | (rd << 3) | rs

    # NOP -> XOR R0, R0 (R0 reads as 0, writes discarded, only flags touched
    # and FlagWen for XOR is just Z,N -> Z=1, N=0; safe placeholder)
    if M == "NOP":
        return (0 << 8) | (ALU_OP["XOR"] << 6) | (0 << 3) | 0

    # I-type
    if M == "LDI":
        if len(A) != 1: raise AsmError(ln, "LDI needs imm")
        v = parse_imm(A[0], ln)
        if not 0 <= v <= 0xF: raise AsmError(ln, f"LDI imm {v} out of 0..15")
        return (1 << 8) | (0b000 << 5) | (0 << 4) | v
    if M == "LDH":
        if len(A) != 1: raise AsmError(ln, "LDH needs imm")
        v = parse_imm(A[0], ln)
        if not 0 <= v <= 0xF: raise AsmError(ln, f"LDH imm {v} out of 0..15")
        return (1 << 8) | (0b000 << 5) | (1 << 4) | v

    if M == "MOV":
        if len(A) != 2: raise AsmError(ln, "MOV needs Rd, Rs")
        rd_name = A[0].upper()
        if rd_name not in MOV_DST:
            raise AsmError(ln, f"MOV dest {rd_name} must be R1..R4")
        rd = MOV_DST[rd_name]
        rs = reg(A[1], ln)
        return (1 << 8) | (0b001 << 5) | (rd << 3) | rs

    if M == "LD":
        if len(A) != 2: raise AsmError(ln, "LD needs Rd, [Ra]")
        rd_name = A[0].upper()
        if rd_name not in LDST_R:
            raise AsmError(ln, f"LD dest {rd_name} must be R2..R5")
        rd = LDST_R[rd_name]
        ra = addr_ref(A[1], ln)
        return (1 << 8) | (0b010 << 5) | (rd << 3) | ra
    if M == "ST":
        if len(A) != 2: raise AsmError(ln, "ST needs Rs, [Ra]")
        rs_name = A[0].upper()
        if rs_name not in LDST_R:
            raise AsmError(ln, f"ST source {rs_name} must be R2..R5")
        rs = LDST_R[rs_name]
        ra = addr_ref(A[1], ln)
        return (1 << 8) | (0b011 << 5) | (rs << 3) | ra

    if M in SHOP:
        if len(A) != 1: raise AsmError(ln, f"{M} needs Rd")
        return (1 << 8) | (0b100 << 5) | (SHOP[M] << 3) | reg(A[0], ln)
    if M in UOP:
        if len(A) != 1: raise AsmError(ln, f"{M} needs Rd")
        return (1 << 8) | (0b101 << 5) | (UOP[M] << 3) | reg(A[0], ln)

    if M in COND:
        if len(A) != 1: raise AsmError(ln, f"{M} needs Jptr (J0..J7)")
        return (1 << 8) | (0b110 << 5) | (COND[M] << 3) | jslot(A[0], ln)
    if M == "JMP":
        if len(A) != 1: raise AsmError(ln, "JMP needs Jptr (J0..J7)")
        return (1 << 8) | (0b111 << 5) | (CTL["JMP"] << 3) | jslot(A[0], ln)
    if M in ("CLC", "SEC", "HALT"):
        return (1 << 8) | (0b111 << 5) | (CTL[M] << 3) | 0

    raise AsmError(ln, f"unknown mnemonic {M!r}")

# --- assemble ------------------------------------------------------------

def tokenize(line):
    # strip comments
    line = line.split(";")[0].rstrip()
    line = line.replace(",", " ")
    return line.split()

def assemble(src):
    labels = {}    # label -> pc
    jlut = [None]*8  # slot -> label
    parsed = []    # list of (pc, mnem, args, raw, ln)
    pc = 0

    for ln_no, raw in enumerate(src.split("\n"), 1):
        stripped = raw.split(";")[0].strip()
        if not stripped:
            continue

        # .jlut directive
        if stripped.lower().startswith(".jlut"):
            rest = stripped[5:].strip()
            for entry in re.split(r"[,\s]+", rest):
                if not entry: continue
                m = re.fullmatch(r"J([0-7])=([A-Za-z_]\w*)", entry)
                if not m: raise AsmError(ln_no, f"bad .jlut entry {entry!r}")
                slot = int(m.group(1)); name = m.group(2)
                if jlut[slot] is not None:
                    raise AsmError(ln_no, f"JLUT slot {slot} already set")
                jlut[slot] = name
            continue

        # label?
        m = re.match(r"^\s*([A-Za-z_]\w*)\s*:\s*(.*)$", raw.split(";")[0])
        rest_after_label = None
        if m:
            lbl = m.group(1); after = m.group(2).strip()
            if lbl in labels:
                raise AsmError(ln_no, f"duplicate label {lbl!r}")
            labels[lbl] = pc
            if not after:
                continue
            rest_after_label = after

        line = rest_after_label if rest_after_label is not None else stripped
        toks = tokenize(line)
        if not toks: continue
        mnem, args = toks[0], toks[1:]
        parsed.append((pc, mnem, args, raw.rstrip(), ln_no))
        pc += 1

    # encode
    code = []
    for (pc_i, mnem, args, raw, ln_no) in parsed:
        bits = encode(mnem, args, ln_no)
        code.append((pc_i, bits, raw, ln_no))

    # resolve JLUT
    jlut_resolved = []
    for i, name in enumerate(jlut):
        if name is None:
            jlut_resolved.append(0)
        else:
            if name not in labels:
                raise AsmError(0, f"JLUT slot {i} references unknown label {name!r}")
            jlut_resolved.append(labels[name])

    return code, jlut_resolved, labels, pc

# --- output --------------------------------------------------------------

def write_mach(path, code, depth=1024):
    nop = (1 << 8) | (0b111 << 5) | (CTL["HALT"] << 3)  # HALT as pad: safe stop
    with open(path, "w") as f:
        f.write("// PICO-9 assembled image, one 9-bit instruction per line\n")
        for (pc, bits, raw, ln) in code:
            cmnt = raw.strip().replace("\t", " ")
            f.write(f"{bits:09b}  // {pc:04d}  {cmnt}\n")
        for i in range(len(code), depth):
            f.write(f"{nop:09b}  // {i:04d}  HALT (pad)\n")

def write_jlut_txt(path, jlut_image, prog_name, pcw=10):
    # One jump target per line, PCW-bit binary, $readmemb format.  JLUT.sv
    # is fixed hardware that $readmemb's this file into an 8-entry table,
    # exactly the way InstROM.sv reads mach_code.txt.  Each entry is the
    # absolute instruction-memory address of a label referenced by the
    # program's BR/JMP instructions; unused slots are 0.
    with open(path, "w") as f:
        f.write(f"// PICO-9 JLUT image for {prog_name}: 8 entries, "
                f"one {pcw}-bit jump target per line\n")
        for i, addr in enumerate(jlut_image):
            f.write(f"{addr:0{pcw}b}  // J{i} = {addr}\n")

def write_listing(path, code, jlut_image, labels, prog_name):
    with open(path, "w") as f:
        f.write(f"PICO-9 listing for {prog_name}\n")
        f.write(f"{'='*40}\n\n")
        f.write("PC    MACHINE      SOURCE\n")
        for (pc, bits, raw, ln) in code:
            f.write(f"{pc:04d}  {bits:09b}  {raw.strip()}\n")
        f.write("\nLabels\n------\n")
        for name, pc in sorted(labels.items(), key=lambda x: x[1]):
            f.write(f"  {name:24s} = {pc}\n")
        f.write("\nJLUT image\n----------\n")
        for i, addr in enumerate(jlut_image):
            f.write(f"  J{i} = {addr}  (0b{addr:010b})\n")

# --- main ---------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser(description="PICO-9 assembler")
    ap.add_argument("asm")
    ap.add_argument("-n", "--name", default=None,
                    help="output basename (default: input stem)")
    ap.add_argument("-o", "--outdir", default=".",
                    help="output directory (default: cwd)")
    ap.add_argument("-d", "--depth", type=int, default=1024,
                    help="pad mach_code.txt to this many lines (default 1024)")
    args = ap.parse_args()

    with open(args.asm) as f:
        src = f.read()

    try:
        code, jlut_image, labels, n_inst = assemble(src)
    except AsmError as e:
        sys.exit(f"assembly failed: {e}")

    import os
    name = args.name or os.path.splitext(os.path.basename(args.asm))[0]
    os.makedirs(args.outdir, exist_ok=True)

    mc_path   = os.path.join(args.outdir, f"{name}_mach_code.txt")
    jlut_path = os.path.join(args.outdir, f"{name}_jlut.txt")
    lst_path  = os.path.join(args.outdir, f"{name}.lst")

    write_mach(mc_path, code, depth=args.depth)
    write_jlut_txt(jlut_path, jlut_image, name)
    write_listing(lst_path, code, jlut_image, labels, name)

    print(f"  {n_inst} instructions assembled")
    print(f"  wrote {mc_path}")
    print(f"  wrote {jlut_path}")
    print(f"  wrote {lst_path}")

if __name__ == "__main__":
    main()
