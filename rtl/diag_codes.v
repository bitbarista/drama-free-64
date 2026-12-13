// ---------------------------------------------------------------------------
// diag_codes — flash-code generator for the DIAG indicator (D7, U1 pin 31).
//
// Emits N blinks, a gap, and repeats. N identifies the board's status. This is
// the reason Rev C exists: ERRATA D-8 records that LED3 "cannot distinguish
// 'BIST not requested' from 'BIST failed' -- both are dark", with the stated
// remedy "report on two pins". D7 is that second pin.
//
// ⚠ WHY THIS IS SHAPED THE WAY IT IS: Fmax, not features.
// An earlier attempt gave LED3 a flash code so one lamp could carry BIST and a
// fault. It was measured and it FAILED THE 57.6 MHz GATE ON ALL EIGHT SEEDS --
// 48.8..56.1 MHz, against 54.1..59.9 without (README section 9, SETTLED.md).
// Two things cost that margin, and this module avoids both:
//
//   1. MULTIPLEXING. Sharing one lamp needed encode logic to fold two meanings
//      into one output. D7 is a dedicated pin, so there is nothing to fold.
//   2. DATAPATH DETECTORS. A dout_oe-gated 8-bit compare ran 52.2..55.2 MHz on
//      its own. NOTHING HERE TOUCHES THE DATA PATH. Every input is a status bit
//      the core already registers for its own use; this module only reads them.
//
// ⚠ READ AGAINST ERRATA F-9 BEFORE ADDING ANYTHING TO THIS FILE. Routed Fmax
// already straddles 57.6 MHz and moves with the placement seed (56.14..60.59
// over six). Any logic added here spends margin the design does not have, and
// the only way to know is to re-sweep PNR_SEED. A feature that closes on one
// seed has not closed.
//
// The whole module is a counter and a small state register clocked at the
// system rate but with no path to or from the bus: the longest combinational
// run is the counter's own carry chain, which the tools handle comfortably.
// ---------------------------------------------------------------------------

`default_nettype none

module diag_codes #(
    // Blink timebase. ⚠ THESE ARE 10 kHz NUMBERS, NOT 48 MHz ONES. This module
    // is clocked by SB_LFOSC, not the system clock (rtl/c64ram_top.v explains
    // why). 2^11 at 10 kHz is ~205 ms, giving a ~410 ms blink period and a
    // ~1.6 s gap -- slow enough to count by eye without a stopwatch. At 48 MHz
    // these same values would blink far too fast to count, and the 48 MHz
    // values (22/16) would give one blink every SEVEN MINUTES here.
    // ⚠ Simulation overrides this; the default is the hardware value and the
    // testbench must not be the thing that decides what the board does.
    parameter integer TICK_BITS = 11,
    // Gap between CODES, in ticks. 8 ticks ~= 1.6 s at the default.
    parameter integer GAP_TICKS = 8,
    // ⚠ GAP WITHIN A CODE -- the grouping pause. People count "3 + 2" far more
    // reliably than they count "5", and the boundary that matters here is 3
    // against 4: three says THIS BOARD is faulty, four and five say the MACHINE
    // is. One miscounted flash sends a repairer down entirely the wrong path.
    // So codes above 3 are split: 4 blinks as 2+2, 5 as 3+2, and neither has to
    // be counted at all -- they are told apart by shape.
    // Must be comfortably shorter than GAP_TICKS or the two gaps look alike.
    parameter integer SPLIT_TICKS = 2
) (
    input  wire clk,
    // --- status, all of it already registered inside the core ---
    input  wire por_done,      // power-on reset complete
    input  wire flash_unlocked, // the SPI port is unlocked for writing
    // ⚠ J13 IS FITTED -- THE FLASH CAN BE REWRITTEN BY ANY PROGRAM.
    // Not a fault, a STANDING RISK, and the only one the owner can act on.
    input  wire flash_armed,
    // ⚠ THE THIRD ANSWER ERRATA D-8 ASKED FOR. "Did not finish" is not "failed":
    // reporting FAIL for a test the bus never let run accuses good hardware.
    input  wire contention,    // something else drove the data bus
    input  wire addr_stuck,    // a multiplexed address line never toggles
    input  wire data_stuck,    // a data line never toggles
    input  wire host_active,   // RAS seen recently -- the machine is running

    output reg  diag = 1'b0    // active HIGH; the wrapper inverts for the pad
);

    // -----------------------------------------------------------------------
    // The vocabulary. Codes are chosen so the MOST ALARMING state has the most
    // blinks -- a user counting flashes should not have to remember whether
    // more is better.
    //
    //   0  dark        not configured, or no power. An unconfigured iCE40
    //                  leaves its pins on internal pull-ups, and the LED sits
    //                  between +3V3 and the pin, so dark IS the unpowered
    //                  state (ERRATA F-7). Nothing to encode.
    // ⚠ CODES ABOVE 3 ARE GROUPED, NOT COUNTED OUT FLAT: 4 is emitted as 2+2 and
// 5 as 3+2, separated by a pause shorter than the one between repeats. They are
// then told apart by SHAPE rather than by counting, which matters because the
// consequential boundary is 3 against 4 -- replace the board, or repair the
// machine -- and that is exactly where a miscount is most expensive.
//
//   1  blink       running, self-test NOT requested (jumper open)
    //   2  blinks      running, self-test PASSED
    //   3  blinks      SELF-TEST FAILED -- the board is faulty
    //   5  blinks      BUS CONTENTION -- something else drove the data bus while
//                  this module was driving it. STICKY: once seen it is
//                  reported until power is cycled, because a fight that
//                  happened is worth knowing about even if it has stopped.
//   4  blinks      no host activity: configured and healthy, but no RAS
    //                  has been seen. The board is fine; the machine is not
    //                  talking to it. This is the one code that separates
    //                  "my board is broken" from "my C64 is broken".
    //   solid on       self-test running (a few hundred ms at power-on)
    //
    // ⚠ 3 OUTRANKS 4. A failed self-test is a fact about this board; silence
    // from the host is a fact about the system. Report the one the user can
    // act on.
    // -----------------------------------------------------------------------
    localparam [2:0] CODE_NONE   = 3'd0,
                     CODE_UNLOCK = 3'd1,
                     // ⚠ 2 AND 3 RETIRED WITH THE SELF-TEST. Left as gaps
                     // rather than renumbered: a repairer who has learned
                     // "three flashes means replace the board" must not find
                     // that three now means something else.
                     // ⚠ 2 REUSED 2026-09-06 -- retired with BIST, and this is
                     // a deliberate reuse rather than a new number, because the
                     // codes above 3 are SPLIT into groups and 2 is a single
                     // group of two blinks: the shape a person can read fastest.
                     CODE_ARMED  = 3'd2,   // J13 fitted -- flash is writeable
                     CODE_FAIL   = 3'd3,   // retired
                     CODE_NOHOST = 3'd4,
                     CODE_FIGHT  = 3'd5,
    // ⚠ 6 AND 7 ARE MACHINE FAULTS, LIKE 4 AND 5, AND OUTRANK A FIGHT BECAUSE
    // THEY EXPLAIN ONE. A line that never toggles is a cause; a bus fight is
    // often its consequence, and naming the consequence sends a repairer to the
    // wrong end of the board. 6 says go and look at the address multiplexers
    // (U13/U25); 7 says look at the data buffers.
                     CODE_ASTUCK = 3'd6,
                     CODE_DSTUCK = 3'd7;

    reg [2:0] code = CODE_NONE;
    always @(posedge clk) begin
        if (!por_done)          code <= CODE_NONE;
        else if (addr_stuck)    code <= CODE_ASTUCK;
        else if (data_stuck)    code <= CODE_DSTUCK;
        else if (contention)    code <= CODE_FIGHT;
        else if (!host_active)  code <= CODE_NOHOST;
        else if (flash_unlocked) code <= CODE_UNLOCK;
        // ⚠⚠ LAST IN THE CHAIN ON PURPOSE, AND THAT IS THE WHOLE DESIGN.
        // The lamp shows ONE code -- first match wins -- so position decides
        // what a new code HIDES. Placed here it can hide nothing: every fault
        // is above it, and it fires only where the lamp would otherwise be
        // DARK. The case it exists for is a board sitting in someone's C64,
        // working perfectly, with the write-protect jumper left fitted after an
        // update. Today that looks identical to a safe board.
        // ⚠ THE KEY IS NOT A SECURITY CONTROL. It is a published 16-byte LFSR
        // sequence -- in this repo, and printed on demand by check_key.py. Its
        // job is to stop the port unlocking BY ACCIDENT on stray bus writes.
        // Against anyone who has read the source it is worth nothing, so J13 is
        // the entire boundary: with it fitted, any program can erase both slots
        // and the boot header, and recovery then needs a programmer and the case
        // open. Making that state VISIBLE is the only lever that works on "the
        // owner forgot", and no amount of logic helps a user who is willing to
        // fit a jumper when a hostile program asks them to.
        else if (flash_armed)   code <= CODE_ARMED;
        else                    code <= CODE_NONE;
    end

    // --- slow timebase -------------------------------------------------------
    // ⚠ `tick` IS A FLIP-FLOP, NOT A DECODE. `wire tick = (div == 0)` costs a
    // 22-input NOR -- three LUT levels -- and it gates the whole sequencer, so
    // those levels land in front of every register below. Registering it puts
    // the wide compare on its own FF-to-FF path and hands the sequencer a
    // clean flop output. The compare is against 1 rather than 0 so the tick
    // still arrives on the clock the counter reaches 0.
    reg [TICK_BITS-1:0] div = 0;
    reg                 tick = 1'b0;
    always @(posedge clk) begin
        div  <= div - 1'b1;                    // free-running, no compare
        tick <= (div == 1);
    end

    // --- blink sequencer -----------------------------------------------------
    // Counts out `code` on/off pairs, then holds dark for GAP_TICKS.
    //
    // ⚠ COUNTS DOWN, AND THAT IS A TIMING DECISION, NOT A STYLE ONE. The first
    // version counted blinks UP and ended the group on
    // `shown + 1'b1 >= {1'b0, code}` -- an adder feeding a comparator, two
    // carry chains in series, and nextpnr put exactly that expression on the
    // critical path (rtl/diag_codes.v:123 in the 43.67 MHz build). Loading
    // `left` with the code and testing `left <= 1` is one LUT.
    // A code of 4 or more is emitted as (code-2) blinks, a short pause, then 2.
    // Codes 1-3 are a single group and unchanged.
    // ⚠ SPLIT EVENLY, NOT "ALL BUT TWO". The old rule (code-2, then 2) gave
    // 6 as 4+2 and 7 as 5+2, and a five-blink group is exactly what grouping
    // exists to avoid. Halving keeps every group at four or fewer and leaves
    // 4 and 5 emitting the shapes they already did -- 2+2 and 3+2 -- so nothing
    // a user has learned to read changes meaning.
    //   4 -> 2+2    5 -> 3+2    6 -> 3+3    7 -> 4+3
    // ⚠ FOUR BITS, NOT THREE. `code + 3'd1` OVERFLOWS at code 7: 7+1 wraps to 0
    // and the first group vanishes, so the most alarming code emitted the
    // fewest blinks. Caught by asserting the total, not the shape.
    wire [3:0] code4 = {1'b0, code};
    wire [2:0] first_group  = (code >= 3'd4) ? ((code4 + 4'd1) >> 1) : code;
    wire [2:0] second_group = (code >= 3'd4) ? (code >> 1)          : 3'd0;

    reg       part  = 1'b0;                    // 0 = first group, 1 = second
    reg [2:0] left  = 3'd0;                    // blinks still owed this group
    reg [4:0] gap   = GAP_TICKS[4:0];          // start dark: see `left` reload
    reg       phase = 0;                       // 0 = lit, 1 = dark

    // ⚠ EVERY EXIT FROM A NON-BLINKING STATE LEAVES A FULL GAP BEHIND IT, and
    // `left` is reloaded from `code` throughout that gap. That is what makes
    // the first group after power-on, after the self-test, and after any
    // change of code a COMPLETE one: a user who looks up at the moment the
    // lamp starts is counting the same number as a user who was already
    // watching. It is also why `gap` initialises to GAP_TICKS rather than 0.
    always @(posedge clk) begin
        if (code == CODE_NONE) begin
            diag  <= 1'b0;
            gap   <= GAP_TICKS[4:0]; phase <= 1'b0; part <= 1'b0;
        end else if (tick) begin
            if (gap != 0) begin
                gap  <= gap - 1'b1;
                diag <= 1'b0;
                // armed for whichever group follows this gap
                left <= part ? second_group : first_group;
            end else if (!phase) begin
                diag  <= 1'b1;                 // light this blink
                phase <= 1'b1;
            end else begin
                diag  <= 1'b0;                 // extinguish it
                phase <= 1'b0;
                if (left <= 3'd1) begin
                    if (!part && second_group != 3'd0) begin
                        gap  <= SPLIT_TICKS[4:0];   // short pause, same code
                        part <= 1'b1;
                    end else begin
                        gap  <= GAP_TICKS[4:0];     // long pause, code repeats
                        part <= 1'b0;
                    end
                end else begin
                    left <= left - 1'b1;
                end
            end
        end
    end

endmodule

`default_nettype wire
