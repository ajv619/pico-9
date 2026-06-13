; Program 3: 16x16 -> 32-bit Two's-Complement Multiply (Shift-and-Add)
; Anthony Villalino, PICO-9, CSE 141L Sp26, Milestone 3.
;
; Spec
;   For N = 0..15:
;     mem[4N+0] = signed MSB of A_N
;     mem[4N+1] = unsigned LSB of A_N
;     mem[4N+2] = signed MSB of B_N
;     mem[4N+3] = unsigned LSB of B_N
;   Produce the 32-bit signed product P_N = A_N * B_N stored as
;     mem[64+4N+0] = P3 (most significant signed byte)
;     mem[64+4N+1] = P2
;     mem[64+4N+2] = P1
;     mem[64+4N+3] = P0 (least significant)
;
; Algorithm
;   1. abs(A), abs(B) using a branch-free sign-mask trick:
;         mask  = sign-extension of the high byte's MSB  (0x00 or 0xFF)
;         |x|   = (x XOR mask) - mask     (works for both signs)
;      Each ASR replicates the sign bit one position; seven ASRs turn a byte
;      into its 8-bit sign mask.  No conditional branch needed.
;   2. negate_flag = A_mask XOR B_mask
;         both negative or both positive  -> 0x00 (result positive)
;         exactly one negative            -> 0xFF (need to negate result)
;   3. Unsigned 16x16 -> 32 multiply, shift-PRODUCT-right form (keeps |A| in
;      16 bits so it never overflows):
;         P[31:0] = 0
;         for k = 0..15:
;           if (low-shifted-out bit of B) == 1:  P[31:16] += A
;           P >>= 1   (32-bit logical right)
;         Bit k of B contributes A*2^k.  Only right shifts (LSR/ROR) are used.
;   4. If negate_flag set, 32-bit two's complement P  (NOT all four bytes,
;      then propagate +1 through the carry chain starting at the LSB).
;   5. Copy P (LSB-first in scratch[132..135]) to result memory (MSB-first
;      at mem[64+4N..67+4N]).
;
; Scratch map (data memory above the result region)
;   128 |A|_hi      129 |A|_lo
;   130 |B|_hi      131 |B|_lo                  (rewritten each shift)
;   132 P0          133 P1     134 P2    135 P3 (LSB-first internal layout)
;   136 negate_flag (0x00 or 0xFF)
;
; Register usage
;   R0 = 0
;   R1 = pointer / temp (LDI/LDH/LD/ST don't touch flags so it doesn't break carry chains)
;   R2 = |A|_hi (live across the inner k loop, shifted left each iter)
;   R3 = |A|_lo (live, shifted left each iter)
;   R4 = temp
;   R5 = temp
;   R6 = N_byte = 4*N (0, 4, 8, ..., 60) (outer counter, also raw-operand pointer)
;   R7 = k counter (0..15) inside the inner loop
;
; JLUT
;   J0 = inner_top
;   J1 = inner_done
;   J2 = do_add_a
;   J3 = after_add_a
;   J4 = do_neg32
;   J5 = after_neg32
;   J6 = outer_top
;   J7 = done

.jlut J0=inner_top, J1=inner_done, J2=do_add_a, J3=after_add_a, J4=do_neg32, J5=after_neg32, J6=outer_top, J7=done

; ---- init ----
; Use AND Rd, R0 (not XOR Rd, Rd).  In 4-state simulation X XOR X = X, so
; XOR-self leaves the register undefined; AND with R0 gives X AND 0 = 0
; deterministically.
init:
  AND R1, R0
  AND R2, R0
  AND R3, R0
  AND R4, R0
  AND R5, R0
  AND R6, R0                  ; N_byte = 0
  AND R7, R0

; ---- outer loop: one iteration per operand pair N ----
outer_top:
  ; exit if N_byte == 64 (after pair N=15 was processed)
  XOR R4, R4
  CLC
  ADD R4, R6                  ; R4 = R6
  LDI 0
  LDH 4                       ; R1 = 0x40 = 64
  SEC
  SUB R4, R1                  ; R4 = R6 - 64
  BEQ J7                      ; done

  ; --- load A (raw) into R2, R3 ---
  LD R2, [R6]                 ; R2 = A_hi raw   = mem[4N+0]
  XOR R1, R1
  CLC
  ADD R1, R6
  INC R1                      ; R1 = 4N+1
  LD R3, [R1]                 ; R3 = A_lo raw

  ; --- compute A_mask in R4 = sign-extension of R2 (0x00 or 0xFF) ---
  MOV R4, R2
  ASR R4
  ASR R4
  ASR R4
  ASR R4
  ASR R4
  ASR R4
  ASR R4                      ; R4 = A_mask

  ; save A_mask to scratch[136] for later XOR with B_mask
  LDI 8
  LDH 8                       ; R1 = 0x88 = 136
  ST R4, [R1]

  ; --- compute |A| in (R2:R3) using mask: (A XOR mask) - mask ---
  XOR R3, R4
  XOR R2, R4
  SEC
  SUB R3, R4                  ; R3 = (R3 XOR mask) - mask  (low)
  SUB R2, R4                  ; R2 = (R2 XOR mask) - mask - borrow  (high)
  ; (R2:R3) = |A|

  ; save |A| to scratch[128], [129] (we'll reload after computing |B|, and
  ; the inner loop will pull it back to R2:R3)
  LDI 0
  LDH 8                       ; R1 = 0x80 = 128
  ST R2, [R1]
  INC R1
  ST R3, [R1]

  ; --- load B (raw) into R2, R3 ---
  XOR R1, R1
  CLC
  ADD R1, R6
  INC R1
  INC R1                      ; R1 = 4N+2
  LD R2, [R1]                 ; R2 = B_hi raw
  INC R1                      ; R1 = 4N+3
  LD R3, [R1]                 ; R3 = B_lo raw

  ; --- compute B_mask in R4 = sign-extension of R2 ---
  MOV R4, R2
  ASR R4
  ASR R4
  ASR R4
  ASR R4
  ASR R4
  ASR R4
  ASR R4                      ; R4 = B_mask

  ; --- compute |B| in (R2:R3) ---
  XOR R3, R4
  XOR R2, R4
  SEC
  SUB R3, R4
  SUB R2, R4
  ; (R2:R3) = |B|

  ; save |B| to scratch[130], [131]
  LDI 2
  LDH 8                       ; R1 = 130
  ST R2, [R1]
  INC R1
  ST R3, [R1]

  ; --- combined negate_flag = A_mask XOR B_mask, save to scratch[136] ---
  LDI 8
  LDH 8                       ; R1 = 136
  LD R5, [R1]                 ; R5 = A_mask
  XOR R4, R5                  ; R4 = A_mask XOR B_mask
  ST R4, [R1]                 ; mem[136] = combined sign indicator

  ; --- init 32-bit product P3:P2:P1:P0 = 0 in scratch[132..135] ---
  XOR R4, R4                  ; R4 = 0
  LDI 4
  LDH 8                       ; R1 = 132 = P0 addr
  ST R4, [R1]
  INC R1
  ST R4, [R1]
  INC R1
  ST R4, [R1]
  INC R1
  ST R4, [R1]                 ; P0..P3 all zero

  ; --- reload |A| into R2:R3 for the inner loop ---
  LDI 0
  LDH 8                       ; R1 = 128
  LD R2, [R1]                 ; R2 = |A|_hi
  INC R1
  LD R3, [R1]                 ; R3 = |A|_lo

  ; --- init k counter ---
  XOR R7, R7

; ---- inner loop: 16 iterations of shift-PRODUCT-right ----
; FIX (final): the old loop shifted the 16-bit multiplicand A left and added
; it (zero-extended) at a fixed position.  But A<<k needs up to 31 bits, so
; every bit shifted above bit 15 was lost -> products that needed A shifted
; past 16 bits (large or negative operands) came out wrong or zero.
;
; New method keeps |A| FIXED in R2:R3 (never shifted) and instead shifts the
; 32-bit product right each iteration:
;     for k = 0..15:
;       if (current B LSB == 1):  P[31:16] += A      (P2 += A_lo, P3 += A_hi+c)
;       P >>= 1   (32-bit logical right: LSR P3, ROR P2, ROR P1, ROR P0)
; Bit k of B then contributes A*2^k exactly, and A never overflows 16 bits.
; Only right shifts are used (LSR/ROR exist; there is no ROL).  R2:R3 hold |A|
; for the whole loop; R4/R5 are the only scratch regs touched.
inner_top:
  ; exit if k == 16
  XOR R4, R4
  CLC
  ADD R4, R7                  ; R4 = k
  LDI 0
  LDH 1                       ; R1 = 0x10 = 16
  SEC
  SUB R4, R1                  ; R4 = k - 16
  BEQ J1                      ; J1 = inner_done

  ; --- right-shift B in scratch.  The old B_lo[0] is this iteration's bit. ---
  LDI 2
  LDH 8                       ; R1 = 130 = B_hi addr
  LD R4, [R1]                 ; R4 = B_hi
  INC R1                      ; R1 = 131 = B_lo addr
  LD R5, [R1]                 ; R5 = B_lo
  LSR R4                      ; B_hi >>= 1 ; C = old B_hi[0]
  ROR R5                      ; B_lo = {Cin, B_lo[7:1]} ; C = old B_lo[0]  <-- the test bit
  ST R5, [R1]                 ; mem[131] = new B_lo
  LDI 2
  LDH 8                       ; R1 = 130
  ST R4, [R1]                 ; mem[130] = new B_hi

  ; C still = old B_lo[0] (ST does not touch flags)
  BCS J2                      ; J2 = do_add_a
  JMP J3                      ; J3 = after_add_a

do_add_a:
  ; P[31:16] += A  (P2 += A_lo, P3 += A_hi + carry).  A = R2:R3, unshifted.
  ; LDI/LDH/LD/ST all preserve C, so the two ADDs form a clean carry chain.
  CLC
  LDI 6
  LDH 8                       ; R1 = 134 = P2
  LD R4, [R1]
  ADD R4, R3                  ; P2 += A_lo
  ST R4, [R1]
  LDI 7
  LDH 8                       ; R1 = 135 = P3
  LD R4, [R1]
  ADD R4, R2                  ; P3 += A_hi + carry
  ST R4, [R1]
after_add_a:

  ; --- shift the 32-bit product right by 1 (logical): P3 -> P2 -> P1 -> P0 ---
  ; LSR seeds C = P3[0]; each ROR pulls the previous byte's outgoing bit in at
  ; bit 7 and pushes its own bit 0 into C.  LD/ST/LDI/LDH preserve C between.
  LDI 7
  LDH 8                       ; R1 = 135 = P3
  LD R4, [R1]
  LSR R4                      ; P3 >>= 1 ; C = old P3[0]
  ST R4, [R1]
  LDI 6
  LDH 8                       ; R1 = 134 = P2
  LD R4, [R1]
  ROR R4                      ; P2 = {Cin, P2[7:1]} ; C = old P2[0]
  ST R4, [R1]
  LDI 5
  LDH 8                       ; R1 = 133 = P1
  LD R4, [R1]
  ROR R4
  ST R4, [R1]
  LDI 4
  LDH 8                       ; R1 = 132 = P0
  LD R4, [R1]
  ROR R4
  ST R4, [R1]

  ; --- k++ ---
  INC R7

  JMP J0                      ; J0 = inner_top

; ---- post inner loop: conditional 32-bit negate of P ----
inner_done:
  LDI 8
  LDH 8                       ; R1 = 136
  LD R4, [R1]                 ; R4 = negate_flag (0x00 or 0xFF)
  AND R4, R4                  ; sets Z
  BEQ J5                      ; J5 = after_neg32 (skip if zero)
  JMP J4                      ; J4 = do_neg32

do_neg32:
  ; load P0..P3 into R2..R5
  LDI 4
  LDH 8                       ; R1 = 132 = P0
  LD R2, [R1]                 ; R2 = P0
  INC R1
  LD R3, [R1]                 ; R3 = P1
  INC R1
  LD R4, [R1]                 ; R4 = P2
  INC R1
  LD R5, [R1]                 ; R5 = P3

  ; bitwise NOT
  NOT R2
  NOT R3
  NOT R4
  NOT R5

  ; +1 carry-chained: INC the LSB (P0); use Cin from INC for the rest.
  ; INC sets Cout = (operand == 0xFF), which becomes 1 iff R2 wraps to 0.
  INC R2
  ADD R3, R0                  ; P1 += 0 + Cin
  ADD R4, R0                  ; P2 += 0 + Cin
  ADD R5, R0                  ; P3 += 0 + Cin

  ; store back
  LDI 4
  LDH 8                       ; R1 = 132 = P0
  ST R2, [R1]
  INC R1
  ST R3, [R1]
  INC R1
  ST R4, [R1]
  INC R1
  ST R5, [R1]
after_neg32:

  ; --- copy scratch P (LSB-first 132..135) -> mem (MSB-first 64+R6..67+R6) ---
  ; dest base = 64 + R6 (P3), then +1 (P2), +2 (P1), +3 (P0).
  ; source: P3 at scratch[135], P2 at [134], P1 at [133], P0 at [132].

  ; mem[64+R6+0] = scratch[135] (P3)
  LDI 7
  LDH 8                       ; R1 = 135
  LD R2, [R1]                 ; R2 = P3
  LDI 0
  LDH 4                       ; R1 = 0x40 = 64
  CLC
  ADD R1, R6                  ; R1 = 64 + R6  (dest for P3)
  ST R2, [R1]

  ; mem[64+R6+1] = scratch[134] (P2)
  LDI 6
  LDH 8                       ; R1 = 134
  LD R2, [R1]
  LDI 0
  LDH 4                       ; R1 = 64
  CLC
  ADD R1, R6                  ; R1 = 64 + R6
  INC R1                      ; R1 = 65 + R6
  ST R2, [R1]

  ; mem[64+R6+2] = scratch[133] (P1)
  LDI 5
  LDH 8                       ; R1 = 133
  LD R2, [R1]
  LDI 0
  LDH 4
  CLC
  ADD R1, R6
  INC R1
  INC R1                      ; R1 = 66 + R6
  ST R2, [R1]

  ; mem[64+R6+3] = scratch[132] (P0)
  LDI 4
  LDH 8                       ; R1 = 132
  LD R2, [R1]
  LDI 0
  LDH 4
  CLC
  ADD R1, R6
  INC R1
  INC R1
  INC R1                      ; R1 = 67 + R6
  ST R2, [R1]

  ; --- advance N_byte += 4 and loop ---
  INC R6
  INC R6
  INC R6
  INC R6
  JMP J6                      ; J6 = outer_top

done:
  HALT
