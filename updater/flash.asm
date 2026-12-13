; ---------------------------------------------------------------------------
; DRAMa Free 64 -- firmware updater
;
; Rewrites the board's own configuration flash, from the C64, over the DRAM
; socket. No programmer, no opening the machine, no returning the board.
;
;   LOAD"FLASH",8,1 : RUN
;
; ⚠ WHY THIS PROGRAM EXISTS AT ALL. If a flaw is found after boards have
; shipped, the alternative is return postage both ways plus the owner's time --
; per board. That risk is larger than any feature on the board, which is why the
; FPGA gives up timing margin to make this possible.
;
; ⚠ THE FPGA HOLDS NO PROTOCOL. It exposes three wires as bits and nothing else:
; no SPI engine, no flash opcodes, no page counter. Everything below -- command
; encoding, addressing, timing -- lives here, in software, on purpose. If the
; flash part is ever second-sourced with different opcodes, THIS file changes
; and the bitstream does not. That matters because the bitstream is the thing
; being replaced; needing a new one to fix the updater would be circular.
;
; ⚠ AND THERE IS NO READBACK. MISO is not wired to the fabric -- handing even one
; bit back to the C64 cost more timing than the whole feature was worth. So the
; busy flag cannot be polled and every wait below is the DATASHEET MAXIMUM, not
; a typical. Verification is done by BOOTING the new image, not by comparing
; bytes back.
; ---------------------------------------------------------------------------

!cpu 6510

; --- the port ---------------------------------------------------------------
; ⚠ ONE ADDRESS DOES EVERYTHING, and it is ordinary RAM the rest of the time.
; Writes to it are snooped by the FPGA on the CAS edge; bit 7 set is a control
; escape, so the three SPI lines live in the low bits.
PORT    = $CF00
;   bit 0 = SCK      bit 1 = MOSI      bit 2 = CS_N (high = deselected)
CS_HI   = %00000100         ; deselected, clock low
CS_LO   = %00000000         ; selected,   clock low
LOCK    = $80               ; control escape: re-lock the port

; --- KERNAL -----------------------------------------------------------------
SETLFS  = $FFBA
SETNAM  = $FFBD
OPEN    = $FFC0
CLOSE   = $FFC3
CHKIN   = $FFC6
CLRCHN  = $FFCC
CHRIN   = $FFCF
READST  = $FFB7
CHROUT  = $FFD2

; --- zero page ---------------------------------------------------------------
; ⚠ ONLY THE PRINT POINTER LIVES IN ZERO PAGE, and only because `lda (ptr),y`
; requires it. Everything else is ordinary RAM inside this program.
;
; One real reason: a pointer at $FF WRAPS. `lda (ptr),y` reads its high byte
; from ptr+1, which is $00 -- a different page entirely. acme warns about it.
;
; ⚠ THE OTHER REASON I ORIGINALLY GAVE WAS FALSE, and is recorded because
; believing it cost hours. I claimed the KERNAL tramples $02/$03 between CHROUT
; calls. MEASURED, IT DOES NOT: a probe that stamped known values into X, Y,
; $02, $03 and $FB-$FE, called CHROUT once and read them back found EVERY ONE
; INTACT. CHROUT preserves far more than it promises. The layout below is
; defensive, not a fix -- there was nothing to fix.
zp_ptr  = $FB               ; $FB/$FC -- the classic free pair

BUF     = $C000             ; 256-byte page buffer, in the free block

; --- BASIC stub: 10 SYS 2061 -------------------------------------------------
* = $0801
        !byte $0b,$08,$0a,$00,$9e,$32,$30,$36,$31,$00,$00,$00

* = $080d

; ============================================================================
; ⚠ BOTH SLOTS ARE WRITTEN, AND THAT IS HOW THE UPDATER AVOIDS EVER HAVING TO ASK
; WHICH ONE IS LIVE. The board cannot tell it -- the iCE40 gives the fabric no way
; to learn its own boot address, and reading the pointer back out of flash was
; built, measured at 4.4 MHz and 0 of 8 seeds, and declined (SETTLED).
;
; So the question is removed instead of answered. THE INVARIANT IS: at rest the
; header points at slot A, and both slots hold the current image. B is therefore
; always the spare, every time, without anyone having to know anything.
;
;   1. write B          -- A is live, so this is safe
;   2. commit to B      -- 0.4 s window
;   3. write A          -- B is live now, so this is safe
;   4. commit to A      -- 0.4 s window; the invariant is restored
;
; Every long operation lands on a slot the board is not booting from. The only
; exposure is the two header writes.
;
; ⚠ AND IF STEP 3 IS INTERRUPTED THE BOARD STILL WORKS -- it boots B, which holds
; the new image -- but the invariant is broken, and a LATER update would write B
; while it is live. Bricking needs TWO interrupted updates. If an update is
; interrupted, run it again and let it finish. That is why step 3's failure
; message says the board is fine rather than that it failed.
main
        lda #<msg_hello
        ldy #>msg_hello
        jsr print
        jsr unlock

; ⚠ DIAGNOSTICS ARE BUILD-TIME, NOT RUNTIME. An end user needs to know
; whether it worked and what to do next; they do not need SR1 or a JEDEC ID, and
; a screen of hex makes a working update look alarming. Built two ways from one
; source so the two cannot drift:
;     acme -f cbm -o updater/flash.prg     updater/flash.asm
;     acme -f cbm -DVERBOSE=1 -o updater/flashdiag.prg updater/flash.asm
!ifdef VERBOSE {
        ; ⚠ IS THE READBACK PATH ITSELF ALIVE? `spi_rdbyte` resets to $00, so a
        ; read of the port BEFORE ANY SPI ACTIVITY must return 00 if the mux in
        ; c64ram.v works, and whatever RAM happens to hold if it does not. This
        ; disambiguates "the flash is silent" from "we cannot read anything" --
        ; SR1 came back $FF twice on 2026-09-06 and those two causes look
        ; identical from the C64.
        lda #<msg_p0
        ldy #>msg_p0
        jsr print
        lda PORT
        jsr print_hex

        ; ⚠ THE SIMPLEST QUESTION THERE IS, ASKED FIRST. $9F returns three
        ; known bytes -- EF 40 15 for the W25Q16JV -- and it is the exact
        ; command iceprog succeeds with. No wake, no unlock ordering, no mode
        ; games: if this comes back EF 40 15 the SPI we generate is correct and
        ; every "the flash is silent" conclusion is wrong. If it comes back
        ; FF FF FF the flash is receiving CS, CLK and DI (all measured at its
        ; own pins, 2026-09-06) and still not answering.
        lda #<msg_jid
        ldy #>msg_jid
        jsr print
        jsr spi_select
        lda #CMD_JEDEC
        jsr spi_byte
        jsr spi_read
        jsr print_hex
        jsr spi_read
        jsr print_hex
        jsr spi_read
        jsr print_hex
        jsr spi_release

}
        jsr flash_wake

!ifdef VERBOSE {
        ; ⚠ THE SAME COMMAND, AFTER THE WAKE. Before it the flash is in deep
        ; power-down and ignores $9F entirely -- FF FF FF. After it, EF 40 15.
        ; The pair is the whole diagnosis on one screen, and it also proves
        ; spi_read: a multi-byte read that returns the right three bytes is not
        ; mis-sampling anything.
        lda #<msg_jid2
        ldy #>msg_jid2
        jsr print
        jsr spi_select
        lda #CMD_JEDEC
        jsr spi_byte
        jsr spi_read
        jsr print_hex
        jsr spi_read
        jsr print_hex
        jsr spi_read
        jsr print_hex
        jsr spi_release

}
        !ifdef VERBOSE {
        ; SR1 before and after WREN, printed for us. Diagnostic only: the
        ; decision is made by flash_check below, in BOTH builds.
        jsr read_status
        pha
        lda #<msg_sr1
        ldy #>msg_sr1
        jsr print
        pla
        jsr print_hex
        jsr write_enable
        jsr read_status
        pha
        lda #<msg_sr2
        ldy #>msg_sr2
        jsr print
        pla
        jsr print_hex
        }

        ; ⚠⚠ REFUSE TO START UNLESS THE FLASH IS PROVABLY ANSWERING AND WRITABLE.
        ; This program is open-loop on the write side: if the flash is not
        ; listening it spends minutes drawing dots and reports success having
        ; written nothing -- 2026-09-05, two full runs, both slots untouched.
        ;
        ; ⚠ THE OLD CHECK WAS ONE READ OF WEL, AND AN UNDRIVEN BUS PASSED IT.
        ; When nothing drives MISO the port reads $FF -- measured on hardware on
        ; 2026-09-06 with the flash asleep, and CERTAIN once SPI_MISO has its
        ; pull-up -- and $FF has bit 1 set. So a sleeping flash, a dead flash, a
        ; broken DO trace or an FT232H left on J12 all read as "WEL set" and the
        ; update went ahead. The comment claimed this one read caught a sleeping
        ; flash; it could not.
        ;
        ; flash_check asks two questions NO CONSTANT BUS VALUE CAN ANSWER:
        ;   1. JEDEC ID is EF 40 15   -- $FF $FF $FF and $00 $00 $00 both fail
        ;   2. WEL goes 0->1 on WREN AND 1->0 on WRDI -- a stuck-high line fails
        ;      the second half, a stuck-low line the first
        ; With J13 out the port is inert and $CF00 reads as RAM, which cannot
        ; produce EF 40 15 either -- so it is still the J13 check.
        jsr flash_check
        bcc +
        lda #<msg_nowel
        ldy #>msg_nowel
        jsr print
        rts
+

        ; ---- pass 1: the spare slot ------------------------------------
        lda #SLOT_B
        sta fl_base
        lda #<msg_pass1
        ldy #>msg_pass1
        jsr print
        jsr erase_slot
        jsr write_image
        bcs .p1_failed
        lda #<msg_commit
        ldy #>msg_commit
        jsr print
        jsr commit

        ; ---- pass 2: the slot we were booting from ---------------------
        lda #SLOT_A
        sta fl_base
        lda #<msg_pass2
        ldy #>msg_pass2
        jsr print
        jsr erase_slot
        jsr write_image
        bcs .p2_failed
        lda #<msg_commit
        ldy #>msg_commit
        jsr print
        jsr commit

        jsr lock_port
        lda #<msg_done
        ldy #>msg_done
        jsr print
        rts

; ⚠ PASS 1 FAILING IS HARMLESS -- nothing was committed, the board still boots
; what it always did. write_image has already printed WHY it failed.
.p1_failed
        jsr lock_port
        lda #<msg_p1fail
        ldy #>msg_p1fail
        jsr print
        rts

; ⚠ PASS 2 FAILING LEAVES A WORKING BOARD ON THE NEW FIRMWARE, and saying
; "not programmed" here would be false and would frighten someone whose machine
; is fine. It IS updated; it is the spare copy that is missing.
.p2_failed
        jsr lock_port
        lda #<msg_p2fail
        ldy #>msg_p2fail
        jsr print
        rts

; ⚠ write_image HAS ALREADY SAID WHY. It knows whether the fault was the disk,
; the magic, the board revision or the checksum, and a second generic message
; here would only bury the specific one.
prog_failed
        jsr lock_port
        rts

; ============================================================================
; Unlock -- 16 bytes, in order, to one address.
;
; ⚠ ANY OTHER WRITE TO PORT BETWEEN THESE RESTARTS THE SEQUENCE IN THE FPGA.
; Nothing else in this program or the KERNAL touches $CF00, and interrupts do
; not either, so the loop is safe as written.
unlock
        ldx #0
-       lda key,x
        sta PORT
        inx
        cpx #16
        bne -
        rts

lock_port
        lda #LOCK
        sta PORT
        rts

; ============================================================================
; Send one byte, MSB first. Two writes per bit: clock low with the data, then
; clock high to shift it in.
;
; ⚠ CS IS HELD LOW THROUGHOUT -- callers assert and release it around whole
; commands, because the flash latches a command only on the rising edge of CS.
spi_byte
        sta fl_tmp
        ldx #8
-       lda #CS_LO
        asl fl_tmp              ; MSB -> carry
        bcc +
        ora #%00000010          ; MOSI high
+       sta PORT                ; clock low, data set up
        ora #%00000001
        sta PORT                ; clock high: the flash samples here
        dex
        bne -
        lda #CS_LO
        sta PORT                ; leave the clock low between bytes
        rts

; ⚠ READ A BYTE FROM THE FLASH. New 2026-09-06: spi_port now samples MISO on
; the rising SCK edge and a READ of $CF00 returns the byte it has shifted in.
; The updater was open-loop until now -- it could not poll the busy flag, could
; not read the status register, and reported success having written nothing.
; Clock out eight zero bits with CS asserted; the flash drives MISO throughout,
; and the port assembles them. Then just LDA PORT.
spi_read
        ldx #8
-       lda #CS_LO
        sta PORT                ; clock low, MOSI low
        ora #%00000001
        sta PORT                ; clock high: the port samples MISO here
        dex
        bne -
        lda #CS_LO
        sta PORT
        lda PORT                ; the assembled byte
        rts

; ⚠ READ STATUS REGISTER. Bit 0 = WIP (busy), bit 1 = WEL (write enable latch),
; bits 4:2 = BP2:BP0 (block protect). This is the measurement the whole evening
; of 2026-09-05 lacked: whether WREN's latch actually sets, and whether the
; protection bits are discarding every erase and program silently.
; ⚠⚠ WAKE THE FLASH BEFORE TALKING TO IT. THIS *WAS* THE WHOLE FAULT.
; CONFIRMED ON HARDWARE 2026-09-06:
;     JEDEC ID (before wake):  FF FF FF   -- ignoring everything
;     SR1 after wake:          00         -- responding, valid
;     SR1 after WREN:          02         -- WEL set, writes now possible
; THE iCE40 LEAVES THE FLASH IN DEEP POWER-DOWN once it has finished loading
; the bitstream. A W25Q16 in that state ignores EVERY command except $AB, so it
; answers nothing and MISO floats to $FF -- which reads exactly like a dead bus,
; a wrong decode, or a chip that is not there. Two days were spent on ownership
; of the SPI pins, on connectivity, and on the port decode, because $FF was read
; as evidence of SILENCE when it was evidence of SLEEP.
; iceprog never sees it: CRESET low means the FPGA never configures, so the
; flash is never put to sleep in the first place. Every success this board ever
; had went through the programmer or the config engine, and neither wakes it.
; ⚠ DO NOT REMOVE THIS. Without it the updater does nothing, silently.
;
; ⚠ WAKE THE FLASH BEFORE TALKING TO IT, AND THIS MAY BE THE WHOLE FAULT.
; The iCE40 boots FROM this flash, so by the time the fabric gets the pins the
; device has just been driven by the configuration engine and is NOT in a known
; command state. A W25Q16 left in continuous-read mode reads the next bytes as
; an ADDRESS, not an opcode -- so it ignores RDSR, ignores WREN, ignores
; everything, and never drives MISO. That is exactly what we see: SR1 reads $FF
; (floating) while CS, SCK and MOSI are all provably correct.
; ⚠ iceprog NEVER SEES THIS because it holds CRESET low, so the flash gets a
; clean start and the FPGA never touched it.
;
;   $FF x4 with CS asserted  -- exits continuous-read / mode bits
;   $AB                      -- release from deep power-down
;   $66 then $99             -- software reset (must be consecutive commands)
flash_wake
        ; ⚠ spi_byte DOES `ldx #8` AND RETURNS X = 0. Counting this loop in X
        ; never terminates -- `dex` from 0 gives $FF and it spins for ever. It
        ; hung on hardware immediately after "PORT READ AT START". Same class as
        ; the CHROUT-destroys-Y scar recorded further down this file: a called
        ; routine owns the registers unless it promises otherwise.
        jsr spi_select
        lda #4
        sta fl_cnt
-       lda #$FF
        jsr spi_byte
        dec fl_cnt
        bne -
        jsr spi_release

        jsr spi_select
        lda #CMD_RELPD
        jsr spi_byte
        jsr spi_release
        lda #1
        jsr delay_ms

        jsr spi_select
        lda #CMD_RSTEN
        jsr spi_byte
        jsr spi_release
        jsr spi_select
        lda #CMD_RST
        jsr spi_byte
        jsr spi_release
        lda #1
        jsr delay_ms
        rts

; -> carry CLEAR if the flash answered EF 40 15 and its WEL bit toggled both
; ways; carry SET otherwise. Leaves WEL clear: erase_slot and write_image each
; send their own WREN, as the datasheet requires before every erase/program.
flash_check
        jsr spi_select
        lda #CMD_JEDEC
        jsr spi_byte
        jsr spi_read
        cmp #$EF
        bne .fc_bad_sel
        jsr spi_read
        cmp #$40
        bne .fc_bad_sel
        jsr spi_read
        cmp #$15
        bne .fc_bad_sel
        jsr spi_release
        jsr write_enable
        jsr read_status
        and #%00000010
        beq .fc_bad             ; WREN did not set WEL: stuck low, or not listening
        jsr write_disable
        jsr read_status
        and #%00000010
        bne .fc_bad             ; WRDI did not clear WEL: stuck high, or not listening
        clc
        rts
.fc_bad_sel
        jsr spi_release
.fc_bad
        sec
        rts

read_status
        jsr spi_select
        lda #CMD_RDSR
        jsr spi_byte
        jsr spi_read
        pha
        jsr spi_release
        pla
        rts

spi_select
        lda #CS_LO
        sta PORT
        rts

spi_release
        lda #CS_HI
        sta PORT
        rts

; ============================================================================
; Flash primitives. Opcodes are W25Q16JV and live HERE, not in the FPGA.
CMD_WREN   = $06
CMD_WRDI   = $04
CMD_PP     = $02
CMD_BE64   = $D8
CMD_SE4K   = $20            ; 4 KB sector erase -- the header's own sector
CMD_RDSR   = $05            ; read status register 1
CMD_JEDEC  = $9F            ; read manufacturer + device ID
CMD_RELPD  = $AB            ; release from deep power-down
CMD_RSTEN  = $66            ; enable reset
CMD_RST    = $99            ; reset device

write_enable
        jsr spi_select
        lda #CMD_WREN
        jsr spi_byte
        jsr spi_release
        rts

write_disable
        jsr spi_select
        lda #CMD_WRDI
        jsr spi_byte
        jsr spi_release
        rts

; send the 24-bit address held in fl_addr (high byte first)
send_addr
        lda fl_addr
        jsr spi_byte
        lda fl_addr+1
        jsr spi_byte
        lda fl_addr+2
        jsr spi_byte
        rts

; ============================================================================
; ⚠ EVERY DELAY BELOW IS A DATASHEET MAXIMUM, because without MISO the busy
; flag cannot be read. Typical values would work almost always, and "almost
; always" on a flash erase is a bricked board.
;   W25Q16JV: page program 3 ms max, 64 KB block erase 2000 ms max.

; delay A milliseconds, A = 1..255 (~985 kHz PAL, so a millisecond is ~985
; cycles; 199 iterations of a 5-cycle loop is close enough for a flash wait)
delay_ms
        sta fl_cnt
-       ldx #199
--      dex                     ; 2
        bne --                  ; 3
        dec fl_cnt              ; 5
        bne -                   ; 3
        rts

; ============================================================================
; Erase the slot. One 64 KB block erase per block; the image is two blocks.
erase_slot
        jsr set_slot_addr
        ldx #2                  ; two 64 KB blocks covers a 102 KB image
-       txa
        pha
        jsr write_enable
        jsr spi_select
        lda #CMD_BE64
        jsr spi_byte
        jsr send_addr
        jsr spi_release
        ; 2000 ms: the 64 KB block erase MAXIMUM. Without MISO the busy
        ; flag cannot be polled, so the datasheet limit is simply waited out.
        ldy #8
.w      lda #250
        jsr delay_ms
        dey
        bne .w
        inc fl_addr             ; next 64 KB block
        pla
        tax
        dex
        bne -
        rts

; ============================================================================
; Stream the image from disk, verify it, and only then move the boot pointer.
;
; ⚠ THE IMAGE DOES NOT FIT IN MEMORY. It is ~102 KB and the machine has 39 KB
; free, so it is never held whole: read a page, program it, discard it. The RAM
; doing that IS this board, which keeps working throughout -- rewriting the flash
; does not disturb the already-configured FPGA.
;
; ⚠ AND THE CHECK HAS TO HAPPEN ON THE WAY PAST. There is no MISO, so a written
; image can never be read back. The 18-byte header gives a length to stream
; against and a CRC to compare at the end; a corrupt download or a half-copied
; file is caught BEFORE the boot pointer moves, and the board keeps running what
; it already has.
HDRBUF  = $C100

write_image
        lda #1
        ldx #8
        ldy #2
        jsr SETLFS
        lda #fname_end - fname
        ldx #<fname
        ldy #>fname
        jsr SETNAM
        jsr OPEN
        ; ⚠ INVERTED BRANCH PLUS JMP. A 6502 branch reaches only +/-128 bytes and
        ; this routine outgrew that the moment verification was added. acme
        ; refuses to assemble rather than silently branching somewhere wrong,
        ; which is the right behaviour and worth not working around by moving
        ; the error handler somewhere less obvious.
        bcc +
        jmp .io_err
+       ldx #1
        jsr CHKIN
        bcc +
        jmp .io_err
+

        ldy #0                  ; the 18-byte header comes first
.rh     jsr CHRIN
        sta HDRBUF,y
        iny
        cpy #18
        bne .rh
        jsr READST
        beq +
        jmp .io_err
+

        ; ⚠ REFUSE ANYTHING THAT IS NOT OURS, BEFORE WRITING A SINGLE BYTE.
        lda HDRBUF+0
        cmp #"D"
        bne .bad_file
        lda HDRBUF+1
        cmp #"F"
        bne .bad_file
        lda HDRBUF+16           ; end marker, so a truncated header is caught
        cmp #"F"
        bne .bad_file
        lda HDRBUF+6            ; board revision
        cmp #"C"
        bne .bad_rev

        ; remaining = length, crc = $FFFF
        lda HDRBUF+8
        sta fl_rem
        lda HDRBUF+9
        sta fl_rem+1
        lda HDRBUF+10
        sta fl_rem+2
        lda #$ff
        sta fl_crc
        sta fl_crc+1

        jsr set_slot_addr
.page
        ldy #0
.fill   jsr CHRIN
        sta BUF,y
        jsr crc_byte            ; fold it in as it goes past
        jsr dec_rem
        beq .last               ; that was the final byte
        iny
        bne .fill
        jsr program_page
        jsr prog_dot            ; ⚠ user feedback -- see prog_dot
        jsr next_page
        jmp .page

.last   jsr program_page        ; the final, possibly partial, page
        jsr CLRCHN
        lda #1
        jsr CLOSE

        ; ⚠ COMPARE BEFORE COMMITTING. This is the whole point of the header.
        lda fl_crc
        cmp HDRBUF+12
        bne .bad_crc
        lda fl_crc+1
        cmp HDRBUF+13
        bne .bad_crc
        clc
        rts

.bad_crc
        lda #<msg_crc
        ldy #>msg_crc
        jmp .fail_msg
.bad_file
        lda #<msg_notours
        ldy #>msg_notours
        jmp .fail_msg
.bad_rev
        lda #<msg_wrongrev
        ldy #>msg_wrongrev
.fail_msg
        pha
        tya
        pha
        jsr CLRCHN
        lda #1
        jsr CLOSE
        pla
        tay
        pla
        jsr print
        sec
        rts
.io_err
        jsr CLRCHN
        lda #1
        jsr CLOSE
        lda #<msg_failed
        ldy #>msg_failed
        jsr print
        sec
        rts

; decrement the 24-bit remaining count; Z set when it reaches zero
dec_rem
        lda fl_rem
        bne +
        lda fl_rem+1
        bne ++
        dec fl_rem+2
++      dec fl_rem+1
+       dec fl_rem
        lda fl_rem
        ora fl_rem+1
        ora fl_rem+2
        rts

; ⚠ CRC16-CCITT, MSB FIRST, POLYNOMIAL $1021 -- the same one mkfirmware.py uses.
; A carries the byte; fl_crc holds the running value, low byte first.
crc_byte
        eor fl_crc+1
        sta fl_crc+1
        ldx #8
.cb     asl fl_crc
        rol fl_crc+1
        bcc .cs
        lda fl_crc
        eor #$21
        sta fl_crc
        lda fl_crc+1
        eor #$10
        sta fl_crc+1
.cs     dex
        bne .cb
        rts

program_page
        jsr write_enable
        jsr spi_select
        lda #CMD_PP
        jsr spi_byte
        jsr send_addr
        ldy #0
-       lda BUF,y
        jsr spi_byte
        iny
        bne -
        jsr spi_release
        lda #3                  ; 3 ms: page program maximum
        jsr delay_ms
        rts

next_page
        inc fl_addr+1
        bne +
        inc fl_addr
+       rts

; ============================================================================
; ⚠ THE SLOT IS A VARIABLE NOW, NOT A CONSTANT. Both slots get written on every
; update -- see the invariant at the top of main -- so every routine that touches
; the flash takes its target from fl_base rather than baking one in.
set_slot_addr
        lda fl_base
        sta fl_addr
        sta fl_addr
        lda #0
        sta fl_addr+1
        sta fl_addr+2
        rts

; ============================================================================
; PROGRESS -- one dot per 4 pages, about 100 across two and a half lines.
;
; ⚠ WITHOUT THIS THE SCREEN SITS DEAD FOR THE WHOLE WRITE. ~407 pages, each a
; 3 ms page program plus the serial load, so the user watches a still screen for
; a long time and concludes it has crashed -- and the one thing they must not do
; is reset the machine while the flash is half written.
;
; ⚠ Y IS THE PAGE-BUFFER INDEX AND CHROUT DESTROYS IT. See the note below: this
; exact mistake printed 21 characters and then wandered off. Save and restore it
; around the call, every time.
prog_dot
        tya
        pha
        dec dot_cnt
        bne .nodot
        lda #4
        sta dot_cnt
        lda #"."
        jsr CHROUT
.nodot  pla
        tay
        rts
dot_cnt !byte 4

; ⚠ CHROUT DOES NOT PRESERVE Y. The KERNAL guarantees A and nothing else, so a
; print loop that keeps its index in Y across the call loses it on the FIRST
; character. This assembled cleanly and printed "DRAMA FREE 64 FIRMWAR" before
; wandering off -- caught only by running it on a real 6502 in VICE, which is
; why gen/vice_run_updater.py exists.
; ============================================================================
; COMMIT -- point the board at the newly written slot.
;
; ⚠ THIS IS THE ONLY STEP THAT CAN BRICK THE BOARD, and it is deliberately last
; and shortest. Everything before it writes a slot the board is NOT booting from,
; so a failure there costs a retry. Here the boot pointer itself is erased and
; rewritten, and between those two operations there is no valid header at all.
;
; ⚠ THE WINDOW IS ABOUT 0.4 SECONDS, NOT MILLISECONDS. A 4 KB sector erase is
; specified at 400 ms MAXIMUM and the page program at 3 ms; without MISO neither
; can be polled, so both are waited out in full. Tell the user not to switch off.
;
; ⚠ AND THE HEADER MUST BE ALONE IN ITS SECTOR. The smallest erase this flash
; offers is 4 KB. With icemulti's default -a16 the first image begins at $0000A0,
; INSIDE that sector, so erasing to move the pointer would take the start of the
; image with it. mkfirmware.py uses -A17 to put the header alone and the slots at
; $020000 and $040000, and re-checks that layout on every build.
commit
        lda fl_base             ; top byte of the slot to boot from
        sta header + 9          ; record 0 IS the cold boot pointer
        lda #0
        sta header + 10
        sta header + 11

        jsr write_enable
        jsr spi_select
        lda #CMD_SE4K
        jsr spi_byte
        lda #0
        jsr spi_byte
        jsr spi_byte
        jsr spi_byte            ; sector at $000000
        jsr spi_release
        ldy #2
.we     lda #200                ; 400 ms, the sector erase maximum
        jsr delay_ms
        dey
        bne .we

        jsr write_enable
        jsr spi_select
        lda #CMD_PP
        jsr spi_byte
        lda #0
        jsr spi_byte
        jsr spi_byte
        jsr spi_byte            ; page at $000000
        ldy #0
.wh     lda header,y
        jsr spi_byte
        iny
        cpy #160
        bne .wh
        jsr spi_release
        lda #3
        jsr delay_ms
        rts

; ⚠ THE INDEX GOES ON THE STACK. Belt and braces, NOT a bug fix: CHROUT was
; measured and preserves X, Y and zero page. The KERNAL only DOCUMENTS A, so
; relying on the rest would be relying on undocumented behaviour -- but keeping
; the index safe is a choice here, not a repair, and the original Y-indexed loop
; worked. Do not "fix" this again on the strength of the documentation alone.
; print A as two hex digits, then a newline. ⚠ CHROUT DESTROYS Y AND X.
print_hex
        pha
        lsr
        lsr
        lsr
        lsr
        jsr .nib
        pla
        and #$0F
        jsr .nib
        lda #13
        jmp CHROUT
.nib    cmp #10
        bcc +
        adc #6                  ; carry set: +7 total, '9'+1 -> 'A'
+       adc #$30
        jmp CHROUT

print
        sta zp_ptr
        sty zp_ptr+1
        ldy #0
-       lda (zp_ptr),y
        beq +
        tya
        pha
        lda (zp_ptr),y
        jsr CHROUT
        pla
        tay
        iny
        bne -
+       rts

; ============================================================================
; Top bytes of the two slot addresses -- $020000 and $040000. The header sits
; alone in sector 0 below them; mkfirmware.py re-checks that layout every build.
SLOT_A  = $02
SLOT_B  = $04

; ⚠ ORDINARY RAM, NOT ZERO PAGE. None of these need indirect addressing, so
; none of them need to compete with the KERNAL for the sixteen bytes everybody
; assumes are free.
fl_addr !byte 0,0,0             ; 24-bit flash address, big end first
fl_cnt  !byte 0
fl_tmp  !byte 0
fl_rem  !byte 0,0,0             ; bytes still to stream
fl_crc  !byte 0,0               ; running CRC16, low byte first
fl_base !byte SLOT_B            ; which slot the current pass is working on

; ⚠ THE MULTIBOOT HEADER, VERIFIED BYTE-FOR-BYTE AGAINST icemulti'S OUTPUT
; (updater/mkfirmware.py re-checks it every build). Five 32-byte records: record
; 0 is the COLD BOOT pointer, records 1-4 are warm-boot images 0-3. Only record
; 0's address is patched at run time -- table offsets 9, 10 and 11.
header
        !byte $7E,$AA,$99,$7E,$92,$00,$00,$44
        !byte $03,$02,$00,$00,$82,$00,$00,$01
        !byte $08,$00,$00,$00,$00,$00,$00,$00
        !byte $00,$00,$00,$00,$00,$00,$00,$00
        !byte $7E,$AA,$99,$7E,$92,$00,$00,$44
        !byte $03,$02,$00,$00,$82,$00,$00,$01
        !byte $08,$00,$00,$00,$00,$00,$00,$00
        !byte $00,$00,$00,$00,$00,$00,$00,$00
        !byte $7E,$AA,$99,$7E,$92,$00,$00,$44
        !byte $03,$04,$00,$00,$82,$00,$00,$01
        !byte $08,$00,$00,$00,$00,$00,$00,$00
        !byte $00,$00,$00,$00,$00,$00,$00,$00
        !byte $7E,$AA,$99,$7E,$92,$00,$00,$44
        !byte $03,$02,$00,$00,$82,$00,$00,$01
        !byte $08,$00,$00,$00,$00,$00,$00,$00
        !byte $00,$00,$00,$00,$00,$00,$00,$00
        !byte $7E,$AA,$99,$7E,$92,$00,$00,$44
        !byte $03,$02,$00,$00,$82,$00,$00,$01
        !byte $08,$00,$00,$00,$00,$00,$00,$00
        !byte $00,$00,$00,$00,$00,$00,$00,$00

; ⚠ GENERATED FROM THE RTL'S OWN LFSR, seed $A5, taps x^8+x^6+x^5+x^4+1.
; updater/check_key.py regenerates this and FAILS if the two ever disagree --
; the key is a constant shared by two languages and nothing else would catch a
; drift until a board in the field refused to unlock.
key    !byte $A5,$4A,$95,$2A,$54,$A9,$53,$A7,$4E,$9D,$3B,$77,$EE,$DD,$BB,$76

fname       !text "FIRMWARE.BIN,P,R"
fname_end

msg_hello   !text "DRAMA FREE 64 FIRMWARE UPDATE",13,13,"NEEDS J13 FITTED AT POWER ON.",13,0
msg_pass1    !text "STEP 1 OF 2 - SPARE SLOT",13,0
msg_pass2    !text "STEP 2 OF 2 - MAIN SLOT",13,0
msg_p1fail   !text "STOPPED. BOARD IS UNCHANGED.",13,0
msg_p2fail   !text "BOARD IS UPDATED AND WORKING.",13,13,"RUN THIS AGAIN TO RESTORE THE SPARE.",13,0
msg_write   !text "WRITING...",13,0
; ⚠ REMOVING J13 IS PART OF FINISHING, NOT AN OPTIONAL TIDY-UP. While it is
; fitted the flash-write port is live, and that port is the only physical
; defence the board's firmware has. "Power cycle to test" left it armed.
msg_done    !text 13,"UPDATE COMPLETE.",13,13,"1. TURN THE C64 OFF.",13,"2. REMOVE THE J13 JUMPER.",13,"3. TURN IT BACK ON.",13,13,"LEAVE J13 OFF FOR NORMAL USE.",13,0
msg_failed   !text "DISK ERROR - NOT PROGRAMMED",13,0
msg_nowel    !text 13,"FLASH IS NOT RESPONDING.",13,"IS J13 FITTED? IS A PROGRAMMER",13,"CONNECTED TO J12? POWER OFF, FIT",13,"J13, UNPLUG J12, POWER ON AND RUN",13,"AGAIN. NOTHING HAS BEEN CHANGED.",13,0
msg_crc      !text "BAD CHECKSUM - NOT COMMITTED",13,0
msg_notours  !text "NOT A DRAMA FREE 64 FIRMWARE FILE",13,0
msg_wrongrev !text "FIRMWARE IS FOR A DIFFERENT BOARD",13,0
; ⚠ LEADING RETURN. The progress dots leave the cursor part-way along a line,
; so this printed as "......COMMITTING - DO NOT SWITCH OFF" -- the one message
; in the program that must be read at a glance, buried in the middle of a row
; of dots. Start it on a fresh line.
msg_commit   !text 13,"COMMITTING - DO NOT SWITCH OFF",13,0
msg_p0       !text "PORT READ AT START (want 00): ",0
msg_jid      !text "JEDEC ASLEEP (expect FF): ",0
msg_jid2     !text "JEDEC AWAKE (want EF 40 15): ",0
msg_sr1      !text "FLASH SR1 AFTER WAKE:  ",0
msg_sr2      !text "FLASH SR1 AFTER  WREN: ",0
