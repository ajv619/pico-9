// RegFile.sv  PICO-9 register file
// 8 general-purpose 8-bit registers R0..R7.
// R0 is hardwired to 0 (writes silently discarded, reads always return 0).
// Two read ports, one write port. Synchronous write, asynchronous read.

module RegFile(
  input              Clk,
  input              Wen,           // write enable
  input       [2:0]  Ra,            // read port A address
  input       [2:0]  Rb,            // read port B address
  input       [2:0]  Wd,            // write port address
  input       [7:0]  Wdat,          // write data
  output      [7:0]  RdatA,         // read data A
  output      [7:0]  RdatB          // read data B
);

  logic [7:0] Core [8];

  // R0 is hardwired to 0 by suppressing any write that targets R0.
  always_ff @(posedge Clk)
    if (Wen && Wd != 3'd0) Core[Wd] <= Wdat;

  // Read ports return 0 for R0, register contents otherwise.
  assign RdatA = (Ra == 3'd0) ? 8'd0 : Core[Ra];
  assign RdatB = (Rb == 3'd0) ? 8'd0 : Core[Rb];

endmodule
