; Program 1: Closest & Farthest Hamming Pairs
; Anthony Villalino, PICO-9, CSE 141L Sp26, Milestone 3.
;
; Spec
;   mem[0..63] = 32 signed 16-bit half-words, MSB at even addr, LSB at odd.
;   For all C(32,2) = 496 ordered pairs (i < j) compute the 16-bit Hamming
;   distance d = popcount(a XOR b) and track the min and max across all pairs.
;   Write min to mem[64], max to mem[65].
;
; Algorithm
;   d = popcount(a_hi XOR b_hi) + popcount(a_lo XOR b_lo)         (range 0..16)
;   The hardware POPCNT covers the byte-level popcount in one cycle; everything
;   else is the loop scaffolding.
;
;   Note: the M2 pseudocode said "for i = 0 to 30 step 2" which only covers
;   pairs (k, j) where the first index k is 0..15 in half-word space and
;   produces 376 pairs, not 496. The correct range is i = 0 to 60 step 2
;   in byte-address space, fixed here. See Milestone 3 changelog.
;
; Register usage
;   R0 = 0 (hardwired)
;   R1 = scratch / constant builder
;   R2 = a_hi (live across the inner loop)
;   R3 = a_lo (live across the inner loop)
;   R4 = b_hi -> d_hi after POPCNT -> d after ADD
;   R5 = b_lo -> d_lo after POPCNT -> min/max scratch during compare
;   R6 = i_ptr (outer pair pointer, byte address)
;   R7 = j_ptr (inner pair pointer, byte address) / temp
;
; JLUT
;   J0 = after_min        merge point after the min-update branch
;   J1 = update_max       store-d-as-max trampoline
;   J2 = after_max        merge point after the max-update branch
;   J4 = outer_top        top of the i loop
;   J5 = inner_top        top of the j loop
;   J7 = done             HALT
;
; Carry discipline
;   ADD/SUB always consume Cin. Every arithmetic op that is NOT meant to chain
;   is preceded by CLC (for ADD) or SEC (for SUB) so it behaves like a single
;   precision op. INC has no Cin (per ALU.sv) so it does not need a clear.

.jlut J0=after_min, J1=update_max, J2=after_max, J4=outer_top, J5=inner_top, J7=done

; ---- init ----
; Use AND Rd, R0 (not XOR Rd, Rd) to clear each working register.
; XOR Rd, Rd works on real hardware but in 4-state simulation X XOR X = X,
; so the registers would stay undefined.  AND with R0 gives X AND 0 = 0
; deterministically, so the loop counters and pointers start in a known
; state on the very first instruction.
init:
  AND R1, R0               ; clear scratch
  AND R2, R0               ; clear a_hi
  AND R3, R0               ; clear a_lo
  AND R4, R0               ; clear b_hi / d
  AND R5, R0               ; clear b_lo / d_lo / min/max scratch
  AND R6, R0               ; clear i_ptr
  AND R7, R0               ; clear j_ptr

  ; mem[64] <- 16 (sentinel high min so first d will replace it)
  LDI 0                    ; R1 = 0x00
  LDH 1                    ; R1 = 0x10 (= 16)
  MOV R2, R1               ; R2 = 16
  LDI 0
  LDH 4                    ; R1 = 0x40 (= 64)
  ST R2, [R1]              ; mem[64] = 16

  ; mem[65] <- 0
  INC R1                   ; R1 = 0x41 (= 65)
  XOR R2, R2               ; R2 = 0
  ST R2, [R1]              ; mem[65] = 0

; ---- outer loop top: R6 = i, advance after a is loaded ----
outer_top:
  ; exit check: if i_ptr == 62, we have processed pair (60,62) already
  XOR R7, R7
  CLC
  ADD R7, R6               ; R7 = R6 (copy, R6 untouched)
  LDI 0xE
  LDH 3                    ; R1 = 0x3E (= 62)
  SEC
  SUB R7, R1               ; R7 = R6 - 62 ; Z=1 iff R6 == 62
  BEQ J7                   ; done

  ; load a_hi, a_lo and bump R6 past them
  LD R2, [R6]              ; R2 = a_hi = mem[i]
  INC R6                   ; R6 = i + 1
  LD R3, [R6]              ; R3 = a_lo = mem[i+1]
  INC R6                   ; R6 = i + 2 = next i AND j_start

  ; seed j_ptr = i + 2
  XOR R7, R7
  CLC
  ADD R7, R6               ; R7 = R6 = i + 2

; ---- inner loop top: R7 = j ----
inner_top:
  ; exit check: if j_ptr == 64, return to outer
  XOR R4, R4
  CLC
  ADD R4, R7               ; R4 = R7 (copy, R7 untouched)
  LDI 0
  LDH 4                    ; R1 = 0x40 (= 64)
  SEC
  SUB R4, R1               ; R4 = R7 - 64 ; Z=1 iff R7 == 64
  BEQ J4                   ; back to outer_top

  ; load b_hi, b_lo and advance R7 past them
  LD R4, [R7]              ; R4 = b_hi = mem[j]
  INC R7                   ; R7 = j + 1
  LD R5, [R7]              ; R5 = b_lo = mem[j+1]
  INC R7                   ; R7 = j + 2 (next inner iter)

  ; d_hi = popcount(a_hi XOR b_hi)
  XOR R4, R2               ; R4 = a_hi XOR b_hi
  POPCNT R4                ; R4 = d_hi (0..8)

  ; d_lo = popcount(a_lo XOR b_lo)
  XOR R5, R3               ; R5 = a_lo XOR b_lo
  POPCNT R5                ; R5 = d_lo (0..8)

  ; d = d_hi + d_lo  (range 0..16)
  CLC
  ADD R4, R5               ; R4 = d

  ; --- update min if d < min, else do nothing ---
  ; min lives in mem[64]; load it into R5, compare, store-back if smaller.
  LDI 0
  LDH 4                    ; R1 = 0x40 (= 64)
  LD R5, [R1]              ; R5 = current min
  SEC
  SUB R5, R4               ; R5 = min - d  (range -16..16, V always 0)
  ; if min - d < 0 (N=1, V=0): d > min -> skip
  ; if min - d == 0       : d == min -> skip
  ; else                  : d < min  -> store d as new min
  BLT J0                   ; J0 = after_min
  BEQ J0
  ST R4, [R1]              ; mem[64] = d
after_min:

  ; --- update max if d > max, else do nothing ---
  INC R1                   ; R1 = 0x41 (= 65)
  LD R5, [R1]              ; R5 = current max
  SEC
  SUB R5, R4               ; R5 = max - d
  ; if max - d < 0 (N=1): d > max -> store d as new max
  BLT J1                   ; J1 = update_max
  JMP J2                   ; J2 = after_max
update_max:
  ST R4, [R1]              ; mem[65] = d
after_max:

  JMP J5                   ; back to inner_top

done:
  HALT
