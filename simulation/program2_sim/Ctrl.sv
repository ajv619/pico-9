// Ctrl.sv  PICO-9 control decoder
// Cracks the 9-bit machine code into a wide control bundle.
// The mapping mirrors the table in the Milestone 1 / 2 report.
//
//   mc[8] = 0  : R-type    fields are aluop[1:0] | Rd[2:0] | Rs[2:0]
//   mc[8] = 1  : I-type    fields are class[2:0] | payload[4:0]
//     class 000 LDI/LDH       H(1) | imm[3:0]
//     class 001 MOV           Rd[1:0] | Rs[2:0]    (Rd in {R1..R4})
//     class 010 LD            Rd[1:0] | Ra[2:0]    (Rd in {R2..R5})
//     class 011 ST            Rs[1:0] | Ra[2:0]    (Rs in {R2..R5})
//     class 100 SHIFT         shop[1:0] | Rd[2:0]
//     class 101 UNARY         uop[1:0]  | Rd[2:0]
//     class 110 BR            cond[1:0] | Jptr[2:0]
//     class 111 JMP/CTL       sub[1:0]  | Jptr/x[2:0]
//
// All signals are pure combinational; no state lives here.

module Ctrl(
  input        [8:0]  mach_code,
  input        [3:0]  Flags,             // {V, C, N, Z} from ALU/Flags reg

  // ALU control
  output logic [3:0]  AluOp,             // see ALU.sv for encoding
  output logic        AluCarryIn,        // = Flags.C for ADD/SUB/ROR
  output logic [3:0]  FlagWen,           // {WenV, WenC, WenN, WenZ}

  // Register file
  output logic [2:0]  Ra,                // RF read port A (Rd source / dest)
  output logic [2:0]  Rb,                // RF read port B (Rs source)
  output logic [2:0]  Wd,                // RF write address
  output logic        WenR,              // RF write enable
  output logic [1:0]  WdatSel,           // 00 ALU, 01 DMem, 10 imm builder

  // Immediate builder (for LDI / LDH writing R1)
  output logic [7:0]  ImmVal,
  output logic        ImmHi,             // 0 = write low nibble (clear high), 1 = write high nibble (keep low)

  // Data memory
  output logic        WenD,              // DMem write enable
  output logic [2:0]  AddrSel,           // selects which RF read port drives Addr (we'll use port B)
  output logic [2:0]  StSrc,             // selects which RF read port drives WDat (we'll use port A)

  // Branch / jump
  output logic        BrEn,              // BR instruction
  output logic        JmpEn,              // unconditional JMP
  output logic [1:0]  Cond,               // branch condition selector
  output logic [2:0]  Jptr,               // index into JLUT

  // Control flags
  output logic        SetCarry,          // SEC
  output logic        ClrCarry,          // CLC
  output logic        Halt               // HALT, drives external done
);

  // Field slices
  wire       type_bit  = mach_code[8];
  wire [1:0] r_aluop   = mach_code[7:6];
  wire [2:0] r_rd      = mach_code[5:3];
  wire [2:0] r_rs      = mach_code[2:0];
  wire [2:0] i_class   = mach_code[7:5];
  wire [4:0] i_payload = mach_code[4:0];

  always_comb begin
    // Default everything to a safe NOP so we never infer latches and
    // never spuriously write any storage element.
    AluOp      = 4'b0000;
    AluCarryIn = 1'b0;
    FlagWen    = 4'b0000;
    Ra         = 3'd0;
    Rb         = 3'd0;
    Wd         = 3'd0;
    WenR       = 1'b0;
    WdatSel    = 2'b00;
    ImmVal     = 8'd0;
    ImmHi      = 1'b0;
    WenD       = 1'b0;
    AddrSel    = 3'd0;
    StSrc      = 3'd0;
    BrEn       = 1'b0;
    JmpEn      = 1'b0;
    Cond       = 2'd0;
    Jptr       = 3'd0;
    SetCarry   = 1'b0;
    ClrCarry   = 1'b0;
    Halt       = 1'b0;

    if (type_bit == 1'b0) begin
      // ----- R-type ALU -----
      Ra      = r_rd;             // Rd is source A and dest
      Rb      = r_rs;             // Rs is source B
      Wd      = r_rd;
      WenR    = 1'b1;
      WdatSel = 2'b00;            // ALU result
      AluOp   = {2'b00, r_aluop}; // R-type ops map directly into ALU op[1:0]

      case (r_aluop)
        2'b00: begin              // ADD with carry-in
          AluCarryIn = Flags[2];  // Flags = {V,C,N,Z}, C is bit 2
          FlagWen    = 4'b1111;   // all four flags updated
        end
        2'b01: begin              // SUB with borrow-in (ARM-style: C=1 = no borrow)
          // FIX (M3): the ALU computes Y = A - B - Cin, so to honor the
          //  ARM convention used everywhere else (BCS = "no borrow"; SEC
          //  before a single-byte SUB), Cin must be the inverted carry.
          //  Previous code AluCarryIn = Flags[2]; broke single-byte SUB
          //  after SEC and prevented multi-byte SUB chains from
          //  propagating borrow.  See M3 changelog.
          AluCarryIn = ~Flags[2];
          FlagWen    = 4'b1111;
        end
        2'b10: FlagWen = 4'b0011; // AND updates Z, N only
        2'b11: FlagWen = 4'b0011; // XOR updates Z, N only
      endcase
    end
    else begin
      // ----- I-type -----
      case (i_class)

        // 000 LDI / LDH : implicit destination R1
        3'b000: begin
          Wd      = 3'd1;
          WenR    = 1'b1;
          WdatSel = 2'b10;        // immediate builder
          ImmHi   = i_payload[4];
          ImmVal  = {4'b0, i_payload[3:0]};
          Ra      = 3'd1;         // read R1 so the builder can preserve the other nibble
        end

        // 001 MOV Rd, Rs   Rd is 2-bit (R1..R4 = encoding 00..11 -> regs 1..4)
        3'b001: begin
          Ra      = i_payload[2:0]; // source through RF read port A
          Wd      = {1'b0, i_payload[4:3]} + 3'd1; // 00->R1, 01->R2, 10->R3, 11->R4
          WenR    = 1'b1;
          WdatSel = 2'b00;          // pass RdatA via ALU? we route through ALU as A+0
          // Trick: route through ALU as ADD with B=R0 and Cin=0 to copy
          AluOp      = 4'b0000;
          AluCarryIn = 1'b0;
          Rb         = 3'd0;        // R0 = 0
        end

        // 010 LD Rd, [Ra]  Rd in {R2,R3,R4,R5} = enc 00..11 -> regs 2..5
        3'b010: begin
          Rb      = i_payload[2:0]; // pointer register on read port B
          Wd      = {1'b0, i_payload[4:3]} + 3'd2; // 00->R2 .. 11->R5
          WenR    = 1'b1;
          WdatSel = 2'b01;          // DMem read data
          AddrSel = i_payload[2:0]; // address comes from pointer register
        end

        // 011 ST Rs, [Ra]  Rs in {R2,R3,R4,R5} = enc 00..11 -> regs 2..5
        3'b011: begin
          Ra      = {1'b0, i_payload[4:3]} + 3'd2; // store source on read port A
          Rb      = i_payload[2:0]; // pointer register on read port B
          WenD    = 1'b1;
          AddrSel = i_payload[2:0];
          StSrc   = {1'b0, i_payload[4:3]} + 3'd2;
        end

        // 100 SHIFT  in-place on Rd, shop[1:0] selects LSL/LSR/ASR/ROR
        3'b100: begin
          Ra         = i_payload[2:0];
          Wd         = i_payload[2:0];
          WenR       = 1'b1;
          WdatSel    = 2'b00;
          AluOp      = {2'b01, i_payload[4:3]};
          AluCarryIn = Flags[2];   // ROR rotates through C
          FlagWen    = 4'b0111;    // updates Z, N, C (V unchanged)
        end

        // 101 UNARY  in-place on Rd, uop[1:0] selects NOT/NEG/POPCNT/INC
        3'b101: begin
          Ra      = i_payload[2:0];
          Wd      = i_payload[2:0];
          WenR    = 1'b1;
          WdatSel = 2'b00;
          AluOp   = {2'b10, i_payload[4:3]};
          case (i_payload[4:3])
            2'b00: FlagWen = 4'b0011;  // NOT  updates Z, N only
            2'b01: FlagWen = 4'b1111;  // NEG  updates all four
            2'b10: FlagWen = 4'b0001;  // POPCNT updates Z only
            2'b11: FlagWen = 4'b1111;  // INC  updates all four
          endcase
        end

        // 110 BR cond, Jptr
        3'b110: begin
          BrEn    = 1'b1;
          Cond    = i_payload[4:3];
          Jptr    = i_payload[2:0];
        end

        // 111 JMP / CTL  sub[1:0]: 00 JMP, 01 CLC, 10 SEC, 11 HALT
        3'b111: begin
          case (i_payload[4:3])
            2'b00: begin
              JmpEn = 1'b1;
              Jptr  = i_payload[2:0];
            end
            2'b01: ClrCarry = 1'b1;
            2'b10: SetCarry = 1'b1;
            2'b11: Halt     = 1'b1;
          endcase
        end

      endcase
    end
  end

endmodule
