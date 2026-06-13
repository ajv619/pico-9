// ALU_tb.sv  Testbench for the PICO-9 ALU
// Walks through every Op encoding with one or two interesting input
// combinations. Designed so the resulting ModelSim wave shows:
//   * ADD producing carry-out and signed overflow
//   * SUB producing borrow (C=0) and no-borrow (C=1)
//   * AND, XOR with both Z and N transitions
//   * All four shift modes including ROR consuming Cin
//   * NOT, NEG (including the -128 overflow corner), POPCNT, INC
// Run: vsim work.ALU_tb ; add wave -r * ; run 5 us

`timescale 1ns/1ps

module ALU_tb;

  logic [3:0] Op;
  logic [7:0] A, B;
  logic       Cin;
  wire  [7:0] Y;
  wire        Cout, V, Z, N;

  ALU DUT(
    .Op   (Op),
    .A    (A),
    .B    (B),
    .Cin  (Cin),
    .Y    (Y),
    .Cout (Cout),
    .V    (V),
    .Z    (Z),
    .N    (N)
  );

  task step(input string label, input [3:0] op, input [7:0] a, b, input cin);
    begin
      Op = op; A = a; B = b; Cin = cin;
      #10;
      $display("%-8s  Op=%b A=%h B=%h Cin=%b -> Y=%h  C=%b V=%b Z=%b N=%b",
                label, op, a, b, cin, Y, Cout, V, Z, N);
    end
  endtask

  initial begin
    // ADD
    step("ADD+0",   4'b0000, 8'h05, 8'h07, 1'b0); // 5 + 7 = 12, no carry
    step("ADD+C",   4'b0000, 8'h05, 8'h07, 1'b1); // 5 + 7 + 1 = 13
    step("ADD CO",  4'b0000, 8'hFF, 8'h01, 1'b0); // 255 + 1 -> 0, C=1
    step("ADD OV",  4'b0000, 8'h7F, 8'h01, 1'b0); // 127 + 1 -> -128, V=1

    // SUB
    step("SUB",     4'b0001, 8'h0A, 8'h03, 1'b0); // 10 - 3 = 7, no borrow
    step("SUB BR",  4'b0001, 8'h03, 8'h0A, 1'b0); // 3 - 10 -> borrow
    step("SUB OV",  4'b0001, 8'h80, 8'h01, 1'b0); // -128 - 1 -> +127, V=1

    // AND / XOR
    step("AND",     4'b0010, 8'b11001100, 8'b10101010, 1'b0);
    step("AND Z",   4'b0010, 8'b11110000, 8'b00001111, 1'b0); // Z=1
    step("XOR",     4'b0011, 8'b11001100, 8'b10101010, 1'b0);
    step("XOR self",4'b0011, 8'h5A, 8'h5A, 1'b0);             // Z=1, N=0

    // Shifts
    step("LSL",     4'b0100, 8'b10000001, 8'h00, 1'b0); // C=1, Y=00000010
    step("LSR",     4'b0101, 8'b10000001, 8'h00, 1'b0); // C=1, Y=01000000
    step("ASR neg", 4'b0110, 8'b10000010, 8'h00, 1'b0); // sign extend
    step("ROR Cin1",4'b0111, 8'b00000001, 8'h00, 1'b1); // C=1, Y=10000000
    step("ROR Cin0",4'b0111, 8'b00000001, 8'h00, 1'b0); // C=1, Y=00000000

    // Unary
    step("NOT",     4'b1000, 8'h55, 8'h00, 1'b0);
    step("NEG 1",   4'b1001, 8'h01, 8'h00, 1'b0); // -> 0xFF
    step("NEG 0",   4'b1001, 8'h00, 8'h00, 1'b0); // -> 0x00, Z=1
    step("NEG min", 4'b1001, 8'h80, 8'h00, 1'b0); // -> 0x80, V=1
    step("POPCNT",  4'b1010, 8'b10110101, 8'h00, 1'b0); // 5 bits set
    step("INC",     4'b1011, 8'h0F, 8'h00, 1'b0);
    step("INC->0",  4'b1011, 8'hFF, 8'h00, 1'b0); // 0xFF + 1 -> 0, C=1

    $finish;
  end

endmodule
