// JLUT.sv  PICO-9 jump lookup table
// 8 entries x PCW bits, initialized from jlut.txt at elaboration time.
//
// This module is program-INDEPENDENT and byte-identical across all three
// programs, exactly like InstROM.sv.  Each program ships its own jlut.txt
// (one 10-bit absolute instruction-memory address per line, in $readmemb
// binary format) the same way it ships its own mach_code.txt.  The
// assembler emits jlut.txt; nothing here is regenerated.
//
// Indexed by the 3-bit Jptr field carried by BR and JMP instructions.

module JLUT #(parameter PCW = 10) (
  input        [2:0]     Jptr,
  output logic [PCW-1:0] Jump
);

  logic [PCW-1:0] Jtable [8];

  initial $readmemb("jlut.txt", Jtable);

  always_comb Jump = Jtable[Jptr];

endmodule
