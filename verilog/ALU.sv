// ALU.sv  PICO-9 arithmetic logic unit
// 8-bit ALU. Strictly arithmetic and logical; address and PC math
// live elsewhere (no operand muxing for addressing modes).
//
// Op encoding (Op[3:0] is built by the control decoder from the
//  9-bit instruction word; the high bits select between R-type and
//  the I-type SHIFT and UNARY classes):
//
//   Op[3:2] = 2'b00  R-type ALU
//      Op[1:0] = 00 ADD  with carry in
//                01 SUB  with borrow in
//                10 AND
//                11 XOR
//
//   Op[3:2] = 2'b01  SHIFT class
//      Op[1:0] = 00 LSL  (shift left, MSB -> C)
//                01 LSR  (logical shift right, LSB -> C)
//                10 ASR  (arithmetic shift right, LSB -> C)
//                11 ROR  (rotate right through carry)
//
//   Op[3:2] = 2'b10  UNARY class
//      Op[1:0] = 00 NOT
//                01 NEG  (two's complement)
//                10 POPCNT (bit count, 0..8 in low 4 bits)
//                11 INC
//
// Flags
//   Z  result is zero
//   N  result MSB (sign)
//   C  carry out / borrow / shift-out bit
//   V  signed overflow (ADD/SUB only)
//
// All four flags are returned to the control path through the Flags
// register; instructions that only update some flags do so by masking
// the FlagWen vector in the top-level wiring (handled in DUT.sv).

module ALU(
  input       [3:0]  Op,            // ALU operation
  input       [7:0]  A,             // operand A  (Rd source)
  input       [7:0]  B,             // operand B  (Rs source)
  input              Cin,           // carry in (from Flags.C)
  output logic [7:0] Y,             // result
  output logic       Cout,          // carry / borrow / shift-out
  output logic       V,             // signed overflow
  output             Z,             // zero
  output             N              // sign
);

  // Internal nets for arithmetic sub-results
  logic [8:0] add_ext, sub_ext;     // 9-bit extended results

  always_comb begin
    // Defaults so synthesis cannot infer latches.
    Y    = 8'd0;
    Cout = 1'b0;
    V    = 1'b0;
    add_ext = {1'b0, A} + {1'b0, B} + {8'd0, Cin};
    sub_ext = {1'b0, A} - {1'b0, B} - {8'd0, Cin};

    case (Op)
      // R-type
      4'b0000: begin                                  // ADD with carry-in
        Y    = add_ext[7:0];
        Cout = add_ext[8];
        V    = (A[7] == B[7]) && (Y[7] != A[7]);
      end
      4'b0001: begin                                  // SUB with borrow-in
        Y    = sub_ext[7:0];
        Cout = ~sub_ext[8];                           // C = 1 means no borrow
        V    = (A[7] != B[7]) && (Y[7] != A[7]);
      end
      4'b0010: Y = A & B;                             // AND
      4'b0011: Y = A ^ B;                             // XOR

      // SHIFT class
      4'b0100: begin                                  // LSL
        Y    = {A[6:0], 1'b0};
        Cout = A[7];
      end
      4'b0101: begin                                  // LSR
        Y    = {1'b0, A[7:1]};
        Cout = A[0];
      end
      4'b0110: begin                                  // ASR
        Y    = {A[7], A[7:1]};
        Cout = A[0];
      end
      4'b0111: begin                                  // ROR through C
        Y    = {Cin, A[7:1]};
        Cout = A[0];
      end

      // UNARY class
      4'b1000: Y = ~A;                                // NOT
      4'b1001: begin                                  // NEG = two's comp
        Y    = (~A) + 8'd1;
        Cout = (A != 8'd0);                           // borrow when A != 0
        V    = (A == 8'h80);                          // -(-128) overflows
      end
      // POPCNT, 0..8.  Sum is assigned straight to 8-bit Y so the adds run
      // in an 8-bit context and every carry is kept.  The earlier
      // { 4'd0, A[0]+...+A[7] } form was wrong: concatenation operands are
      // self-determined (IEEE 1800 sec 11.6), so the sum collapsed to a
      // 1-bit (parity) result instead of a true population count.
      4'b1010: Y = A[0]+A[1]+A[2]+A[3]+A[4]+A[5]+A[6]+A[7];
      4'b1011: begin                                  // INC
        Y    = A + 8'd1;
        Cout = (A == 8'hFF);
        V    = (A == 8'h7F);
      end

      default: Y = 8'd0;
    endcase
  end

  assign Z = (Y == 8'd0);
  assign N = Y[7];

endmodule
