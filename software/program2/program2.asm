; Program 2: Closest & Farthest Arithmetic Pairs
; Anthony Villalino, PICO-9, CSE 141L Sp26, Milestone 3.
;
; Spec
;   mem[0..63] = 32 signed 16-bit half-words, MSB at even addr, LSB at odd.
;   For every pair (i, j), i < j in half-word index space, compute
;       absDiff = | a - b |     where a, b are the two signed 16-bit values
;   Track the unsigned-16-bit min and max of absDiff across all C(32,2) = 496
;   pairs and report:
;       mem[66] = MSB of min   mem[67] = LSB of min
;       mem[68] = MSB of max   mem[69] = LSB of max
;
; Algorithm
;   1. Subtract byte-wise (low first, then high with borrow) into (R2:R3).
;      a was in (R2:R3), b in (R4:R5).  After SUB R3,R5 ; SUB R2,R4 the pair
;      (R2:R3) holds a - b as signed 16-bit.
;   2. If sign bit of R2 is set, 16-bit-negate (R2:R3).  Now (R2:R3) = |a-b|.
;   3. Unsigned 16-bit compare against mem[66:67] (min).  Load min into (R4:R5),
;      compute min - absDiff byte-wise.  If C=1 at the high SUB, min >= absDiff,
;      so absDiff <= min and we can safely write absDiff back (the == case is
;      a harmless re-write).
;   4. Same shape for max at mem[68:69], with the BCS test inverted (BCS skips
;      the update because max >= absDiff means no improvement).
;
;   Because the inner-loop SUB destroys a in (R2:R3), a is reloaded from
;   mem[i] / mem[i+1] at the top of every inner iteration.  R6 is kept at i
;   (not advanced) so it is the reload pointer; R1 carries i+1 inside the
;   reload.  R7 carries j independently.
;
; Register usage
;   R0 = 0 (hardwired)
;   R1 = scratch / constant builder / temp pointer
;   R2 = a_hi  ->  diff_hi  ->  absDiff_hi
;   R3 = a_lo  ->  diff_lo  ->  absDiff_lo
;   R4 = b_hi temp  ->  min_hi/max_hi temp
;   R5 = b_lo temp  ->  min_lo/max_lo temp
;   R6 = i_ptr (frozen at i across the inner loop)
;   R7 = j_ptr (advanced as the inner loop walks)
;
; JLUT
;   J0 = update_min
;   J1 = after_min
;   J2 = after_max
;   J3 = do_negate
;   J4 = after_negate
;   J5 = advance_i   (was outer_top; advance_i falls through into outer_top)
;   J6 = inner_top
;   J7 = done
;
; Carry discipline (after the M3 Ctrl.sv fix)
;   SEC before a fresh single-byte SUB.  Chained SUBs propagate borrow
;   correctly without further intervention.  CLC before a fresh ADD.

.jlut J0=update_min, J1=after_min, J2=after_max, J3=do_negate, J4=after_negate, J5=advance_i, J6=inner_top, J7=done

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
  AND R7, R0
  ; i_ptr starts at -2 (0xFE); advance_i bumps it to 0 on the first pass.
  AND R6, R0                ; R6 = 0
  LDI 0xE
  LDH 0xF                   ; R1 = 0xFE = -2
  CLC
  ADD R6, R1                ; i_ptr = -2 (MOV can't target R6, so build via ADD)

  ; mem[66] = 0xFF, mem[67] = 0xFF  (max-unsigned sentinel for min)
  LDI 0xF
  LDH 0xF                   ; R1 = 0xFF
  MOV R2, R1                ; R2 = 0xFF
  LDI 2
  LDH 4                     ; R1 = 0x42 = 66
  ST R2, [R1]               ; mem[66] = 0xFF
  INC R1                    ; R1 = 0x43 = 67
  ; R2 still 0xFF
  ST R2, [R1]               ; mem[67] = 0xFF

  ; mem[68] = 0x00, mem[69] = 0x00 (zero sentinel for max)
  XOR R2, R2                ; R2 = 0
  LDI 4
  LDH 4                     ; R1 = 0x44 = 68
  ST R2, [R1]               ; mem[68] = 0
  INC R1                    ; R1 = 0x45 = 69
  ST R2, [R1]               ; mem[69] = 0

; ---- advance i by 2, then fall into outer_top ----
; Entered two ways: (1) fall-through from init with i = -2, so the first pass
; sets i = 0; (2) BEQ J5 from the inner-loop exit, advancing to the next i.
; This is the outer-loop increment that was previously missing.
advance_i:
  INC R6
  INC R6                    ; i += 2

; ---- outer loop top: R6 = i ----
outer_top:
  ; exit if i_ptr == 62 (so pair (60,62) has just been finished)
  XOR R7, R7
  CLC
  ADD R7, R6                ; R7 = R6
  LDI 0xE
  LDH 3                     ; R1 = 0x3E = 62
  SEC
  SUB R7, R1                ; R7 = R6 - 62
  BEQ J7                    ; done

  ; seed j_ptr = i + 2.  R6 stays at i so the inner loop can reload a.
  XOR R1, R1
  CLC
  ADD R1, R6                ; R1 = i
  INC R1                    ; R1 = i + 1
  INC R1                    ; R1 = i + 2
  XOR R7, R7
  CLC
  ADD R7, R1                ; R7 = i + 2 = j_start

; ---- inner loop top: R7 = j ----
inner_top:
  ; exit if j_ptr == 64
  XOR R4, R4
  CLC
  ADD R4, R7                ; R4 = R7
  LDI 0
  LDH 4                     ; R1 = 0x40 = 64
  SEC
  SUB R4, R1                ; R4 = R7 - 64
  BEQ J5                    ; back to outer_top

  ; reload a from mem[i] / mem[i+1].  R6 still has i.
  LD R2, [R6]               ; R2 = a_hi
  XOR R1, R1
  CLC
  ADD R1, R6
  INC R1                    ; R1 = i + 1
  LD R3, [R1]               ; R3 = a_lo

  ; load b from mem[j] / mem[j+1] and advance R7
  LD R4, [R7]               ; R4 = b_hi
  INC R7
  LD R5, [R7]               ; R5 = b_lo
  INC R7                    ; R7 = j + 2

  ; 16-bit signed subtract: (R2:R3) <- (R2:R3) - (R4:R5)  ( = a - b )
  SEC
  SUB R3, R5                ; R3 = a_lo - b_lo ; sets borrow
  SUB R2, R4                ; R2 = a_hi - b_hi - borrow ; sets N and V for the 16-bit diff

  ; FIX (final): negate iff a < b SIGNED.  The correct signed test after a
  ; subtract is BLT = (N xor V), using the real V from SUB R2,R4 above.  The
  ; old code did "SEC; SUB R2,R0" to force V=0 and branch on N alone -- that is
  ; only right when a-b fits in 16-bit signed.  When |a-b| > 32767 the diff
  ; overflows (V=1), N alone is wrong, and the magnitude got negated the wrong
  ; way -- which is exactly why the MAXIMUM distance (always a large pair) was
  ; wrong while the minimum (small pairs, no overflow) passed.  The 16-bit
  ; magnitude itself is fine: |a-b| <= 65535 fits in 16 bits, and a 16-bit
  ; two's-complement negate yields the correct unsigned magnitude.
  BLT J3                    ; J3 = do_negate  (a < b signed, i.e. N xor V)
  JMP J4                    ; J4 = after_negate
do_negate:
  ; 16-bit two's complement: (R2:R3) <- ~(R2:R3) + 1
  NOT R3                    ; R3 = ~R3
  NOT R2                    ; R2 = ~R2
  INC R3                    ; R3 += 1 ; sets C = 1 iff R3 was 0xFF (wrap)
  ADD R2, R0                ; R2 += 0 + Cin (= C from INC)
after_negate:
  ; (R2:R3) is now absDiff = |a - b|

  ; --- compare absDiff against min in mem[66:67] ---
  LDI 2
  LDH 4                     ; R1 = 0x42 = 66
  LD R4, [R1]               ; R4 = min_hi
  INC R1                    ; R1 = 67
  LD R5, [R1]               ; R5 = min_lo

  ; compute min - absDiff byte-wise:  R4:R5 <- (R4:R5) - (R2:R3)
  SEC
  SUB R5, R3                ; R5 = min_lo - absDiff_lo
  SUB R4, R2                ; R4 = min_hi - absDiff_hi - borrow
  ; C=1 (no overall borrow) iff  min >= absDiff (unsigned 16-bit)
  BCS J0                    ; J0 = update_min
  JMP J1                    ; J1 = after_min
update_min:
  ; store absDiff into mem[66:67].  R1 is currently 67; rebuild to 66.
  LDI 2
  LDH 4                     ; R1 = 66
  ST R2, [R1]               ; mem[66] = absDiff_hi
  INC R1                    ; R1 = 67
  ST R3, [R1]               ; mem[67] = absDiff_lo
after_min:

  ; --- compare absDiff against max in mem[68:69] ---
  LDI 4
  LDH 4                     ; R1 = 0x44 = 68
  LD R4, [R1]               ; R4 = max_hi
  INC R1                    ; R1 = 69
  LD R5, [R1]               ; R5 = max_lo

  SEC
  SUB R5, R3                ; R5 = max_lo - absDiff_lo
  SUB R4, R2                ; R4 = max_hi - absDiff_hi - borrow
  ; C=1 iff  max >= absDiff  -> we do NOT improve; C=0 iff absDiff > max -> update.
  BCS J2                    ; skip if max >= absDiff
  ; fall through to update_max
  LDI 4
  LDH 4                     ; R1 = 68
  ST R2, [R1]               ; mem[68] = absDiff_hi
  INC R1                    ; R1 = 69
  ST R3, [R1]               ; mem[69] = absDiff_lo
after_max:

  JMP J6                    ; back to inner_top

done:
  HALT
