// ---------------------------------------------------------------------------
// spi_port -- let the C64 reprogram this board's own configuration flash.
//
// ⚠ WHY THIS CAN EXIST AT ALL. The board's only connection to the machine is a
// DRAM socket, but the FPGA sits BETWEEN the C64 and the SPI flash it boots
// from. Once configuration finishes the iCE40 releases those four pins for
// ordinary use, so the fabric can drive the flash itself. The traces are
// already on the board; they were simply config-only.
//
// ⚠ THE FPGA IS DELIBERATELY DUMB AND THE C64 DOES THE PROTOCOL. There is no
// SPI state machine, no shift register, no clock divider and no knowledge of
// flash commands here -- just four wires exposed as bits. A 6502 bit-banging at
// ~4 us per SPI bit rewrites a 102 KB image in about four seconds, which is
// nothing for an operation done once. Two things are bought by keeping it this
// side of the socket:
//
//   1. LOGIC. This design has no Fmax to spare (ERRATA F-9); an SPI master
//      would have to be paid for in the 48 MHz domain.
//   2. FLASH COMMANDS STAY IN SOFTWARE. If the flash part is ever substituted,
//      a different erase or program opcode is a change to the .prg, not a new
//      bitstream -- which would be a bootstrap problem, since the bitstream is
//      the thing being replaced.
//
// ⚠ THERE IS NO READBACK, AND THAT IS THE WHOLE REASON THIS FITS. Handing MISO
// back to the C64 -- even one bit, even through the screen writer's own trick of
// writing it into RAM -- measured 0 of 8 seeds across three architectures, best
// 57.07 against a 57.6 gate. Getting data BACK to the machine is the thing this
// design cannot afford, and it has cost every feature that needed it today.
//
// ⚠ SO VERIFICATION IS BY CHECKSUM AND BY WRITING BOTH SLOTS, NOT BY COMPARING
// BYTES BACK.
//
// ⚠⚠ THIS COMMENT PREVIOUSLY DESCRIBED A WARM-BOOT RECOVERY THAT DOES NOT EXIST.
// It said the updater test-boots the new image with SB_WARMBOOT and only then
// rewrites the header. SB_WARMBOOT IS NOT INSTANTIATED ANYWHERE IN THIS DESIGN,
// and warm-boot testing was DECLINED on 2026-08-31 (SETTLED.md): a test boot
// necessarily crashes the machine, because reconfiguring wipes SPRAM, so the
// user is asked to run a commit step at the worst possible moment to reach for
// the power switch. The description outlived the decision -- the same trap as
// J12 pin 1, the reset hold, and the BIST jumper. Corrected 2026-09-01.
//
// What actually protects an update:
//
//   1. an 18-byte header on the image carries a CRC16, and the updater REFUSES
//      TO COMMIT on a mismatch -- which catches the realistic failure, a corrupt
//      download or a half-copied file
//   2. BOTH slots are written with the same image, so the boot header does not
//      have to be moved to choose between them and there is no "which slot is
//      live" question to get wrong
//   3. the header sector is rewritten last
//
// The only unrecoverable window is that final 256-byte header write, measured in
// milliseconds -- the same exposure as any BIOS update, and the same warning.
//
// Status polling needs no readback either: the datasheet maximums (3 ms page
// program, 400 ms sector erase) are simply waited out by the 6502.
// ---------------------------------------------------------------------------

`default_nettype none

module spi_port #(
    // ⚠ SIXTEEN BYTES, IN ORDER, TO ONE ADDRESS, WITH ANY WRONG BYTE RESETTING
    // THE WHOLE SEQUENCE. A running C64 writes ~500,000 times a second, so the
    // question is not "is this unlikely" but "can ordinary software do it by
    // accident". It cannot: filling or testing memory walks ADDRESSES, and this
    // needs sixteen specific values written CONSECUTIVELY to the SAME address.
    //
    // ⚠ BUT THE KEY IS NOT A SECRET AND MUST NOT BE TREATED AS ONE. It is in the
    // open repository and extractable from any shipped .prg, so it defends
    // against ACCIDENT only. A malicious program -- a "demo", a cracked game --
    // could type it deliberately and then erase the flash, leaving the board
    // permanently dead: precisely the outcome this feature exists to prevent.
    // ⚠ THE REAL DEFENCE IS THE J13 JUMPER, AND IT IS FOLDED INTO THE THREE
    // OUTPUT REGISTERS BELOW -- not into this module's reset, and not into a
    // gate after it. All three were measured on the same seed:
    //
    //   no gate at all                              59.26 MHz
    //   gating the module's reset condition         56.4  (2.8 MHz of mean)
    //   a LUT between the registers and the pads    54.87
    //   folded into the register inputs             see below
    //
    // ⚠ A LUT BETWEEN A REGISTER AND ITS PAD IS THE EXPENSIVE ONE, and it cost
    // the same whether the gate did anything or was tied to a constant -- so it
    // was never the jumper. Those registers pack INTO the I/O cell; anything in
    // between breaks that. Folding the condition into the register's INPUT cone
    // leaves the output driving the pad directly, and the input cone sits in the
    // CAS domain, which has 251 MHz of headroom.
    //
    // With the jumper out, CS is held HIGH and SCK LOW, so no SPI transaction
    // can reach the flash whatever this module believes its state to be.
    parameter integer KEY_LEN  = 16,
    parameter [7:0]   KEY_SEED = 8'hA5,
    // ⚠ A SECOND KEY, AND CHOOSING IT IS NOT ARBITRARY. This one only asks the
    // board to PAINT ITS REPORT; the other arms a flash erase. They arrive at
    // the same address, so someone reaching for a diagnostic must not be able to
    // reach the flash by mistyping.
    //
    // ⚠ $5A WAS WRONG AND "THE SEEDS ARE DIFFERENT" IS NOT THE TEST. A maximal
    // -length LFSR has ONE cyclic sequence of 255 values, so two seeds are two
    // PHASES of it -- and one key's tail is then literally another key's head.
    // $5A sits 13 steps behind $A5, so the report key ENDED with $A5 $4A $95,
    // which is exactly how the unlock key BEGINS: typing the report key left the
    // flash matcher 3 of 16 advanced. Structural, not bad luck.
    //
    // $4B is the ANTIPODE of $A5 on that cycle -- phase 16 against 144, so 127
    // steps away in one direction and 128 in the other. Any distance greater
    // than KEY_LEN cannot overlap, and this is the furthest one available, so it
    // stays safe if the key ever gets longer. updater/check_key.py verifies the
    // property by SIMULATING the matcher, not by comparing prefixes.
    parameter [7:0]   RPT_SEED = 8'h4B
) (
    // ⚠ CLOCKED BY THE C64'S OWN CAS EDGE, NOT BY THE 48 MHz SYSTEM CLOCK.
    // Everything this module does is caused by a bus write, and a bus write IS a
    // CAS edge -- so there is no reason for any of it to exist in the fast
    // domain. Putting it there cost the design 5 MHz and never got it back:
    // the key comparator reads `din_l`, which drives the SPRAM write data, and
    // hanging an 8-bit compare on that net is the same fanout mistake that cost
    // the 8-bit contention detector 3.3 MHz before `rdata_r` was reused instead.
    // The CAS domain routes at 251 MHz against a ~1 MHz bus. It is free.
    input  wire       cas_n,         // the clock: a write is a CAS edge
    input  wire       por_done,
    input  wire       enable,        // J13 fitted -- the hardware gate
    input  wire       sel,           // this write is addressed to the port
    input  wire [7:0] wdata,         // and this is what it carries

    output reg        unlocked = 1'b0,
    // ⚠ A PULSE, NOT A LEVEL. The screen writer latches `run` and finishes on
    // its own, so the request only has to be SEEN. Holding it would re-arm the
    // paint every time the machine went quiet.
    output reg        report   = 1'b0,
    output reg        sck      = 1'b0,
    output reg        mosi     = 1'b0,
    output reg        cs_n     = 1'b1,   // deselected until asked otherwise
    // ⚠ READBACK, WHICH THIS DESIGN COULD NOT AFFORD UNTIL NOW. The comment
    // above says handing MISO to the C64 measured 0 of 8 seeds, best 57.07
    // against a 57.6 gate -- and what it lost to was the SPRAM arbitration mux
    // that served BIST and the screen writer. Both were removed on 2026-09-05
    // and routed Fmax went 61.73 -> 75.56 MHz, so there is room now.
    // Without this the updater is OPEN-LOOP: it cannot poll the busy flag, it
    // cannot read the status register, and it reports success having possibly
    // written nothing. That is exactly what it did all evening.
    input  wire       miso,
    output reg  [7:0] rdbyte   = 8'h00
);

    // ⚠ AN LFSR, NOT A STORED TABLE. Sixteen constants would be sixteen 8-bit
    // comparators; one LFSR is eight flip-flops and four XORs, and the .prg
    // reproduces the sequence in a handful of 6502 instructions. Maximal-length
    // taps for 8 bits: x^8 + x^6 + x^5 + x^4 + 1.
    function [7:0] lfsr_next;
        input [7:0] v;
        begin
            lfsr_next = {v[6:0], v[7] ^ v[5] ^ v[4] ^ v[3]};
        end
    endfunction

    reg [7:0] key = KEY_SEED;
    reg [4:0] idx = 5'd0;

    // ⚠ THE REPORT KEY IS MATCHED SEPARATELY AND UNCONDITIONALLY. It is not
    // behind `unlocked`, not behind `enable`, and not behind J13: painting text
    // into the machine's own screen RAM is not a privileged act, and requiring
    // the programming jumper for it would mean opening the case -- which is the
    // entire problem this exists to solve. The flash gate is untouched.
    reg [7:0] rkey = RPT_SEED;
    reg [4:0] ridx = 5'd0;
    always @(negedge cas_n) begin
        report <= 1'b0;
        if (!por_done) begin
            rkey <= RPT_SEED; ridx <= 5'd0;
        end else if (sel) begin
            if (wdata == rkey) begin
                rkey <= lfsr_next(rkey);
                ridx <= ridx + 5'd1;
                if (ridx == KEY_LEN[4:0] - 5'd1) begin
                    report <= 1'b1;              // one CAS cycle, ~1 us
                    rkey   <= RPT_SEED;
                    ridx   <= 5'd0;
                end
            end else begin
                rkey <= RPT_SEED;                // any wrong byte restarts
                ridx <= 5'd0;
            end
        end
    end

    always @(negedge cas_n) begin
        // ⚠ LOCKED AND DESELECTED UNTIL THE FPGA IS CONFIGURED AND RESET. Never
        // leave CS asserted: a stray clock on a selected flash is a write.
        if (!por_done) begin
            unlocked <= 1'b0; key <= KEY_SEED; idx <= 5'd0;
            cs_n <= 1'b1; sck <= 1'b0; mosi <= 1'b0;
        // ⚠ `enable` GATES THE WHOLE PORT, NOT JUST THE OUTPUTS. This was
        // `else if (sel)`, with `enable` applied only to sck/mosi/cs_n below --
        // so a board with J13 OUT still matched the key, still set `unlocked`,
        // and still lit CODE_UNLOCK on the DIAG lamp, while cs_n was forced high
        // and the flash was never selected. The one piece of positive feedback
        // the updater gives said nothing about whether the port was live, and I
        // spent an evening trusting it. If the jumper is out the port does not
        // exist: no key, no unlock, no code.
        end else if (sel && enable) begin
            if (!unlocked) begin
                if (wdata == key) begin
                    key <= lfsr_next(key);
                    idx <= idx + 5'd1;
                    if (idx == KEY_LEN[4:0] - 5'd1) unlocked <= 1'b1;
                end else begin
                    // ⚠ ANY WRONG BYTE RESTARTS FROM THE BEGINNING, including a
                    // byte that happens to be the FIRST key byte. Restarting at
                    // index 1 instead would let a repeated value creep forward.
                    key <= KEY_SEED;
                    idx <= 5'd0;
                end
            end else if (wdata[7]) begin
                // control escape. SPI needs three bits, so bit 7 is free.
                unlocked <= 1'b0;                // $80.. = lock again
                key      <= KEY_SEED;
                idx      <= 5'd0;
                cs_n     <= 1'b1;
                sck      <= 1'b0;
            end else begin
                sck  <= wdata[0] & enable;
                mosi <= wdata[1] & enable;
                cs_n <= wdata[2] | ~enable;
                // ⚠ SAMPLE ON THE RISING EDGE WE ARE ABOUT TO CREATE. SPI mode
                // 0: the flash drives MISO on the FALLING edge, so the bit is
                // already settled when we take SCK high. `~sck` makes this the
                // edge, not the level -- a held-high clock must not shift.
                if (wdata[0] && !sck && enable) rdbyte <= {rdbyte[6:0], miso};
            end
        end
    end

endmodule

`default_nettype wire
