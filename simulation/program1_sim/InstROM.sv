// InstROM.sv  PICO-9 instruction memory
// Read-only 9-bit-wide ROM. Address width is parameterizable but PICO-9
// uses up to 10-bit PCs (JLUT entries are 10-bit absolute addresses).
// For Milestone 2 we read from mach_code.txt (one 9-bit binary value per
// line). The contents do not have to be a real program yet, they just
// have to exercise the fetch unit (sequential fetch + taken branch).

module InstROM #(parameter PCW = 10) (
  input        [PCW-1:0] PC,
  output logic [8:0]     mach_code
);

  localparam DEPTH = 1 << PCW;
  logic [8:0] Core [DEPTH];

  initial $readmemb("mach_code.txt", Core);

  always_comb mach_code = Core[PC];

endmodule
