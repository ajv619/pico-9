// ProgCtr_tb.sv  Testbench for the PICO-9 program counter
// Exercises every fetch-unit feature the M2 spec asks for:
//   * synchronous reset to Start_Addr while Start = 1
//   * sequential increment when Start = 0 and Jen = 0
//   * absolute jump when Jen = 1 (target driven from JumpTarget)
//   * back-to-back jumps to different targets (covers JMP and taken BR)
// Run: vsim work.ProgCtr_tb ; add wave -r * ; run 4 us

`timescale 1ns/1ps

module ProgCtr_tb;

  localparam PCW = 10;

  logic            Clk = 0;
  logic            Start = 1;
  logic [PCW-1:0]  Start_Addr = 10'd0;
  logic            Jen = 0;
  logic [PCW-1:0]  Jump = 10'd0;
  wire  [PCW-1:0]  PC;

  ProgCtr #(.PCW(PCW)) DUT(
    .Clk        (Clk),
    .Start      (Start),
    .Start_Addr (Start_Addr),
    .Jen        (Jen),
    .Jump       (Jump),
    .PC         (PC)
  );

  // 100 ns period clock to match the course test benches
  always #50 Clk = ~Clk;

  initial begin
    $display("time  PC   Start Jen Jump");
    $monitor("%4t   %0d    %0b    %0b   %0d", $time, PC, Start, Jen, Jump);

    // 1. Hold Start asserted; PC should park at Start_Addr (0 then 7)
    Start_Addr = 10'd0;
    #200;
    Start_Addr = 10'd7;
    #200;

    // 2. Release Start; PC should count 7, 8, 9, 10, ...
    Start = 0;
    #500;

    // 3. Assert Jen with Jump = 25; next cycle PC = 25
    Jump = 10'd25;
    Jen  = 1;
    #100;
    Jen  = 0;
    #300;

    // 4. Back-to-back jump to a different target (simulates JMP after a BR)
    Jump = 10'd100;
    Jen  = 1;
    #100;
    Jen  = 0;
    #300;

    // 5. Reassert Start mid-run; PC should snap back to Start_Addr.
    Start_Addr = 10'd512;
    Start = 1;
    #200;
    Start = 0;
    #400;

    $finish;
  end

endmodule
