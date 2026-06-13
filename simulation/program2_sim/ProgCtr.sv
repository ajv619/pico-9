// ProgCtr.sv  PICO-9 program counter (fetch unit address generator)
// Holds the address of the current instruction.
// Next-PC mux:
//   start  -> Start_Addr  (testbench-driven reset to program entry point)
//   Jen    -> Jump        (taken branch or unconditional JMP, target from JLUT)
//   else   -> PC + 1      (sequential)
// No PC-relative arithmetic; the +1 incrementer lives here, not in the ALU.

module ProgCtr #(parameter PCW = 10) (
  input                    Clk,
  input                    Start,         // testbench start request
  input             [PCW-1:0] Start_Addr, // program entry point
  input                    Jen,           // take the jump this cycle
  input             [PCW-1:0] Jump,       // target from JLUT
  output logic      [PCW-1:0] PC
);

  always_ff @(posedge Clk)
    if      (Start) PC <= Start_Addr;
    else if (Jen)   PC <= Jump;
    else            PC <= PC + 1'b1;

endmodule
