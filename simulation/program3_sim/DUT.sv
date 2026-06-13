// DUT.sv  PICO-9 top-level
// Module name and the `dm` instance of `dat_mem` are dictated by the
// CSE 141L test benches (test_bench_new.sv etc.).
// Pulls together: ProgCtr, InstROM, JLUT, Ctrl, RegFile, ALU,
// Flags register, immediate builder, and dat_mem.

module DUT(
  input        clk,
  input        start,
  output logic done
);

  localparam PCW = 10;

  // ---- Fetch unit ----
  wire [PCW-1:0] PC;
  wire [PCW-1:0] JumpTarget;
  wire [8:0]     mach_code;
  wire           Jen;
  wire [2:0]     Jptr;

  ProgCtr #(.PCW(PCW)) PC1(
    .Clk        (clk),
    .Start      (start),
    .Start_Addr ({PCW{1'b0}}),
    .Jen        (Jen),
    .Jump       (JumpTarget),
    .PC         (PC)
  );

  InstROM #(.PCW(PCW)) IR1(
    .PC        (PC),
    .mach_code (mach_code)
  );

  JLUT #(.PCW(PCW)) JL1(
    .Jptr (Jptr),
    .Jump (JumpTarget)
  );

  // ---- Flags register ----
  logic [3:0] Flags;            // {V, C, N, Z}
  wire  [3:0] FlagWen;
  wire        SetCarry, ClrCarry;
  wire        ALU_Z, ALU_N, ALU_C, ALU_V;

  always_ff @(posedge clk) begin
    if (start) Flags <= 4'b0000;
    else begin
      if (SetCarry)   Flags[2] <= 1'b1;
      else if (ClrCarry) Flags[2] <= 1'b0;
      else if (FlagWen[2]) Flags[2] <= ALU_C;

      if (FlagWen[0]) Flags[0] <= ALU_Z;
      if (FlagWen[1]) Flags[1] <= ALU_N;
      if (FlagWen[3]) Flags[3] <= ALU_V;
    end
  end

  // ---- Control decoder ----
  wire [3:0]  AluOp;
  wire        AluCarryIn;
  wire [2:0]  Ra, Rb, Wd;
  wire        WenR;
  wire [1:0]  WdatSel;
  wire [7:0]  ImmVal;
  wire        ImmHi;
  wire        WenD;
  wire [2:0]  AddrSel, StSrc;
  wire        BrEn, JmpEn;
  wire [1:0]  Cond;
  wire        Halt;

  Ctrl C1(
    .mach_code  (mach_code),
    .Flags      (Flags),
    .AluOp      (AluOp),
    .AluCarryIn (AluCarryIn),
    .FlagWen    (FlagWen),
    .Ra         (Ra),
    .Rb         (Rb),
    .Wd         (Wd),
    .WenR       (WenR),
    .WdatSel    (WdatSel),
    .ImmVal     (ImmVal),
    .ImmHi      (ImmHi),
    .WenD       (WenD),
    .AddrSel    (AddrSel),
    .StSrc      (StSrc),
    .BrEn       (BrEn),
    .JmpEn      (JmpEn),
    .Cond       (Cond),
    .Jptr       (Jptr),
    .SetCarry   (SetCarry),
    .ClrCarry   (ClrCarry),
    .Halt       (Halt)
  );

  // ---- Register file ----
  wire [7:0] RdatA, RdatB;
  logic [7:0] WdatR;

  RegFile RF1(
    .Clk   (clk),
    .Wen   (WenR),
    .Ra    (Ra),
    .Rb    (Rb),
    .Wd    (Wd),
    .Wdat  (WdatR),
    .RdatA (RdatA),
    .RdatB (RdatB)
  );

  // ---- ALU ----
  wire [7:0] AluY;

  ALU A1(
    .Op   (AluOp),
    .A    (RdatA),
    .B    (RdatB),
    .Cin  (AluCarryIn),
    .Y    (AluY),
    .Cout (ALU_C),
    .V    (ALU_V),
    .Z    (ALU_Z),
    .N    (ALU_N)
  );

  // ---- Immediate builder for LDI / LDH writing R1 ----
  // LDI: write low nibble, clear high nibble (preserve R1[3:0] = imm; R1[7:4] = 0)
  // LDH: write high nibble, keep low nibble (preserve R1[3:0]; R1[7:4] = imm)
  // ImmVal[3:0] holds the 4-bit immediate either way; ImmHi selects placement.
  wire [7:0] ImmBuilt = ImmHi
                      ? {ImmVal[3:0], RdatA[3:0]}   // LDH: hi <- imm, lo <- current R1 low
                      : {4'd0,        ImmVal[3:0]}; // LDI: hi <- 0,   lo <- imm

  // ---- Data memory nets (forward-declared so the write-back mux below
  //  can reference DMemRdat; the dat_mem instance is wired up further down). ----
  wire [7:0] DMemRdat;
  wire [7:0] DMemAddr = RdatB;  // pointer register routed through read port B
  wire [7:0] DMemWDat = RdatA;  // store data comes from read port A

  // ---- Write-back mux ----
  always_comb begin
    case (WdatSel)
      2'b00:   WdatR = AluY;
      2'b01:   WdatR = DMemRdat;
      2'b10:   WdatR = ImmBuilt;
      default: WdatR = AluY;
    endcase
  end

  // ---- Data memory (instance MUST be named dm for the test bench) ----

  dat_mem dm(
    .clk     (clk),
    .wen     (WenD),
    .addr    (DMemAddr),
    .dat_in  (DMemWDat),
    .dat_out (DMemRdat)
  );

  // ---- Branch resolution ----
  // Cond encoding from the BR instruction
  //   00 BEQ  Z = 1
  //   01 BNE  Z = 0
  //   10 BLT  signed less than  (N xor V)
  //   11 BCS  C = 1
  logic Taken;
  always_comb begin
    case (Cond)
      2'b00: Taken =  Flags[0];                 // Z
      2'b01: Taken = ~Flags[0];                 // !Z
      2'b10: Taken =  Flags[1] ^ Flags[3];      // N xor V
      2'b11: Taken =  Flags[2];                 // C
    endcase
  end

  assign Jen = JmpEn | (BrEn & Taken);

  // ---- Done signal ----
  // Latched so it survives one cycle after HALT decodes, which is what
  // the testbench is waiting on.
  always_ff @(posedge clk) begin
    if (start)      done <= 1'b0;
    else if (Halt)  done <= 1'b1;
  end

endmodule
