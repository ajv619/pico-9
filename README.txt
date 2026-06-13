================================================================================
PICO-9 - A 9-bit Custom RISC Processor
Anthony Villalino  |  CSE 141L, Spring 2026  |  Final Project (Detailed Report)
================================================================================

PICO-9 is a custom 9-bit RISC processor designed and verified in SystemVerilog.
All three target programs run on identical hardware; only the instruction-memory
image (mach_code.txt) and the jump table (jlut.txt) change between programs.

Submission option: Detailed Project Report. The full report is the file
"CSE 141L Final Project Report - Villalino.docx" (and .pdf). It covers the
architecture, ISA, every module, the three programs, a synthesis proof, and a
complete changelog since Milestone 3. This README is the quick-start for setting
up and running the design.


--------------------------------------------------------------------------------
QUICK START (synthesize + simulate)
--------------------------------------------------------------------------------
To SIMULATE a program in ModelSim/QuestaSim (no file swapping needed):
  1. cd into simulation/programN_sim/  (N = 1, 2, or 3). Each folder is
     self-contained: the eight .sv files, that program's mach_code.txt and
     jlut.txt, the course test bench, and the ten test vectors test0..test9.txt.
  2. Point ModelSim's working directory at that folder.
  3. Paste the block from that folder's commands.txt, or run:
       vlib work
       vmap work work
       vlog -sv DUT.sv ProgCtr.sv InstROM.sv Ctrl.sv RegFile.sv ALU.sv dat_mem.sv JLUT.sv <that program's test bench>
       vsim -voptargs="+acc" work.test_bench
       run -all
     (Program 1 test bench is test_bench_new.sv; Program 2 is
      test_bench2_new.sv; Program 3 is test_bench3_new.sv. All three declare
      module test_bench.)

To SYNTHESIZE in Quartus:
  Create a project with the eight .sv files from any programN_sim/ folder, set
  DUT as the top-level entity, target Cyclone IV E EP4CE40F29C6, and run
  Analysis & Synthesis. The RTL is identical for all three programs, so this is
  done once. See QUARTUS_STEPS.txt in simulation/ for the full walkthrough and
  the RTL Viewer / resource-usage screenshots (also in finalProjQuartus/).

To RE-ASSEMBLE a program from source (optional):
  cd software/programN
  python3 ../assembler/pico9_asm.py programN.asm -n programN
  This regenerates programN_mach_code.txt and programN_jlut.txt.

Testbenches: the course test benches are used UNMODIFIED. The unmodified
originals are in course_testbenches/; a copy sits in each simulation folder.


--------------------------------------------------------------------------------
WHAT WORKS / WHAT DOES NOT
--------------------------------------------------------------------------------
  Program 1 - Hamming-distance pairs ....... PASS  Min 10/10, Max 10/10
  Program 2 - Arithmetic-difference pairs .. PASS  Min 10/10, Max 10/10
  Program 3 - 16x16 signed multiply ........ PASS  160/160 products (10/10)

  All three programs pass every one of the ten randomized course test vectors,
  verified in QuestaSim/ModelSim. Screenshots of the transcript output and the
  result-memory waveforms are in program1/, program2/, and program3/.

  Known issues / challenges:
    No known remaining issues, all three programs are correct on all inputs.
    Final verification surfaced and fixed four bugs worth noting:

      * ALU POPCNT width bug. {4'd0, A[0]+...+A[7]} collapsed to a 1-bit
        parity result (concatenation operands are self-determined in width,
        IEEE 1800 11.6). Assigning the sum straight to the 8-bit Y gives a
        true 0-8 count. (Broke Program 1.)

      * Program 2 infinite loop. The outer-loop index was initialized but
        never incremented, so the i==62 exit never fired. Fixed by adding an
        advance_i step (i += 2) on each outer iteration.

      * Program 2 maximum wrong for large differences. The signed difference
        a-b was evaluated in 16 bits and the negate decision used N alone
        (V forced to 0). When |a-b| > 32767 the subtract overflows (V=1), so
        the magnitude was negated the wrong way, the maximum distance is
        always a large pair, so Max failed while Min passed. Fixed by using
        the real signed test BLT = (N xor V).

      * Program 3 multiply lost high bits. The 16-bit multiplicand was shifted
        LEFT each iteration; A<<k needs up to 31 bits, so bits above 15 were
        dropped and large/negative products were wrong. Rewrote the inner loop
        to the shift-PRODUCT-right method: keep |A| fixed in 16 bits, add it to
        the high half of the 32-bit product, and shift the product right by 1.


--------------------------------------------------------------------------------
ARCHITECTURE AT A GLANCE
--------------------------------------------------------------------------------
  Instruction width   9 bits, fixed length
  Datapath width      8 bits
  Instruction memory  1024 x 9-bit ROM (InstROM.sv, 10-bit PC)        [<= 2^10]
  Data memory         256 x 8-bit, single-port, sync-write/async-read [<= 2^8]
  Register file       8 registers, 2 read ports / 1 write port        [2R/1W]
  Jump table (JLUT)   8 entries x 10-bit absolute address             [<= 32]
  Control             single-cycle, combinational decoder + flag register
  Handshake           clk / start / done (done latched on HALT)

  Machine class: register-register, with an implicit-R1 immediate builder
  (LDI/LDH) and a load/store path through pointer registers. R0 is hardwired 0.


--------------------------------------------------------------------------------
ISA SUMMARY
--------------------------------------------------------------------------------
  R-type, mc[8]=0:  0 | aluop[1:0] | Rd[2:0] | Rs[2:0]
    ADD / SUB (carry-chained) , AND , XOR

  I-type, mc[8]=1:  1 | class[2:0] | payload[4:0]
    000 LDI/LDH   load 4-bit immediate into low/high nibble of R1
    001 MOV       Rd <- Rs
    010 LD        Rd <- DMem[Ra]
    011 ST        DMem[Ra] <- Rs
    100 SHIFT     LSL / LSR / ASR / ROR (in place)
    101 UNARY     NOT / NEG / POPCNT / INC (in place)
    110 BR        BEQ / BNE / BLT / BCS  -> JLUT[Jptr]
    111 JMP/CTL   JMP -> JLUT[Jptr] , CLC , SEC , HALT

  Flags are {V, C, N, Z}, held in a register and consumed by branches the cycle
  after they are set. ADD/SUB chain through carry for multi-byte arithmetic
  (ARM convention: C=1 means "no borrow").


--------------------------------------------------------------------------------
THE THREE PROGRAMS
--------------------------------------------------------------------------------
  1. Hamming-distance pairs (software/program1/)
     32 signed 16-bit values in mem[0..63]; finds the min and max Hamming
     distance over all C(32,2) pairs, writing them to mem[64] and mem[65].
     Uses the hardware POPCNT.

  2. Arithmetic-difference pairs (software/program2/)
     Pairwise arithmetic over 16-bit operands using the carry-chained ADD/SUB.

  3. 16x16 signed multiply (software/program3/)
     Shift-and-add; no hardware multiplier primitive.


--------------------------------------------------------------------------------
REPOSITORY LAYOUT
--------------------------------------------------------------------------------
  README.txt                this file
  verilog/                  canonical RTL + unit testbenches
    DUT.sv                  top level (ProgCtr, InstROM, JLUT, Ctrl, RegFile,
                            ALU, dat_mem)
    Ctrl.sv  ALU.sv  RegFile.sv  ProgCtr.sv
    InstROM.sv  JLUT.sv  dat_mem.sv
    ALU_tb.sv  ProgCtr_tb.sv
  software/
    assembler/pico9_asm.py  two-pass PICO-9 assembler (Python 3, no deps)
    programN/               .asm source, _mach_code.txt, _jlut.txt, .lst
  simulation/               ready-to-run, self-contained ModelSim bundles
    programN_sim/           RTL + that program's mach_code.txt/jlut.txt + course
                            test bench + test vectors + commands.txt
    HOW_TO_RUN.txt
    QUARTUS_STEPS.txt
  course_testbenches/       unmodified course test benches + test vectors


--------------------------------------------------------------------------------
CHANGES SINCE MILESTONE 3
--------------------------------------------------------------------------------
  Full detail is in the report changelog. The changes since Milestone 3 are
  five items, four of them bug fixes and one a structural change:

    1. ALU POPCNT width bug (ALU.sv). The count collapsed to a 1-bit parity
       result; assigning the sum to the 8-bit Y restores a true 0-8 count.
       This had broken Program 1.
    2. JLUT is now data, not generated RTL (JLUT.sv). JLUT.sv reads jlut.txt
       with $readmemb, the same way InstROM reads mach_code.txt, so the
       synthesizable source is identical for all three programs and only the
       data files change.
    3. Program 2 outer loop never advanced (program2.asm). The outer index was
       never incremented, so the program ran forever. Added an advance_i step
       that adds two to the index each outer pass.
    4. Program 2 maximum wrong on large pairs (program2.asm). The sign test for
       the absolute value now uses the signed compare BLT (N xor V) instead of
       the high byte's sign bit alone, which fixes differences over 32767.
    5. Program 3 multiply lost high bits (program3.asm). Rewrote the inner loop
       to shift the 32-bit product right instead of shifting the 16-bit
       multiplicand left, so no bits are dropped.

  There are no programmer-visible ISA changes since Milestone 3.
