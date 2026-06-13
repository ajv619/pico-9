// dat_mem.sv  PICO-9 data memory
// 256 x 8 single-port synchronous-write, async-read RAM.
// Module name and internal "core" array name are dictated by the
// course test benches (test_bench_new.sv etc.), which reference
// D1.dm.core to preload data and check results.

module dat_mem(
  input              clk,
  input              wen,           // write enable from control decoder
  input       [7:0]  addr,          // byte address (256 byte address space)
  input       [7:0]  dat_in,        // data to write
  output      [7:0]  dat_out        // data read out (combinational)
);

  logic [7:0] core [256];

  always_ff @(posedge clk)
    if (wen) core[addr] <= dat_in;

  assign dat_out = core[addr];

endmodule
