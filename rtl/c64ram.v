// ---------------------------------------------------------------------------
// c64ram — FPGA replacement for the eight 4164 DRAMs of a Commodore 64 (250407)
//
// Target: Lattice iCE40UP3K / UP5K (SG48)
// Build:  nextpnr-ice40 --up5k (the UP5K is what is fitted; see syn/synth.sh)
//
// See EDD (../README.md). Section references below are to that document.
//
// Architecture note (§5.5.1) — the single most important structural decision:
// the row, column and write-data registers are clocked DIRECTLY by the incoming
// RAS/CAS edges, not sampled by the system clock. The bus only guarantees
// tRAH = 20 ns / tCAH = 25 ns / tDH = 30 ns of hold after each edge (§3.3), which
// a 2-FF synchroniser cannot meet at any achievable clock. Capturing on the edge
// itself matches what the original DRAM did internally.
// ---------------------------------------------------------------------------

`default_nettype none

module c64ram (
    input  wire       clk,          // SB_HFOSC, nominal 48 MHz; the REQUIREMENT is
                                    // 57.6 MHz = 48 + 20% (industrial part, EDD 5.2)

    // --- C64 DRAM socket side (post level-translation) ---
    input  wire       ras_n,        // row address strobe
    input  wire       cas_n,        // CASRAM from the PLA (§2.4) — RAM accesses only
    input  wire       we_n,         // write enable, active low
    input  wire [7:0] ma,           // multiplexed address from U13/U25 (§2.3)
    input  wire       spi_miso,     // flash DO -- readback for the updater
    input  wire [7:0] din,          // data in  (socket pin 2, tied to pin 14)
    output wire [7:0] dout,         // data out (socket pin 14)
    output wire       dout_oe,      // drive enable for the data path

    // --- housekeeping ---
    // NOTE: CDONE is deliberately absent. It is a dedicated configuration pin
    // and cannot be read from the fabric; the "not configured" term of the
    // reset hold is wire-ORed on the board (EDD §5.8). This output supplies
    // only the "self-test running" term.
    // ⚠ THIS WAS bist_req_n AND IT NO LONGER GATES BIST. The self-test is
    // unconditional; this jumper now does one thing, and it is the only
    // physical defence the flash has. Renamed rather than reused under the
    // old name: a pin called bist_req_n that arms a flash erase is exactly
    // the trap this project has hit three times.
    input  wire       prog_req_n,   // J13: programming enable, active low
    input  wire       cpu_silent,   // from the LFOSC timer in c64ram_top
    // ⚠ NOTHING THAT DEPENDS ON ACCUMULATED TRAFFIC MAY BE REPORTED UNTIL THIS
    // IS HIGH. See the note in c64ram_top: a machine that crashes early leaves
    // the accumulators half-filled, and an ungated verdict then names a line
    // that was never used rather than one that is broken.
    input  wire       bus_mature,
    output wire       reset_hold_n, // open-drain: holds the C64 in reset (§5.8)
    output wire       led_activity, // LED2 — CAS pulse stretcher
    output wire       led_bist,     // LED3 — BIST pass/fail
    // ⚠ STATUS FOR THE DIAG FLASH CODES (D7, Rev C). Read-only taps on state
    // this module already keeps for its own use -- adding them costs no logic
    // and, critically, adds NOTHING TO THE DATA PATH. ERRATA D-8's remedy for
    // "LED3 cannot distinguish 'not requested' from 'failed'" is "report on two
    // pins"; these are what the second pin reports.
    // ⚠ OUTPUTS, NOT HIERARCHICAL REFERENCES. u_core.bist_en works in Icarus
    // and is not something to rely on through yosys.
    output wire       stat_por_done,
    // ⚠ "DID NOT FINISH" IS NOT "FAILED", AND CONFLATING THEM IS THE WHOLE BUG.
    output wire       stat_contention,
    // ⚠ SCREEN DIAGNOSTIC. `stat_wr_seen` is HIGH while a bus WRITE has happened
    // recently -- the wrapper times it on SB_LFOSC, because the VIC never writes
    // and so a write is the only proof the CPU is executing. `msg_go` comes back
    // the other way. ⚠ A LEVEL, NOT A TOGGLE: see the stretcher below.
    output wire [7:0] stat_fight_bits,
    // ⚠ TWO BITS, NOT 48. Evaluated in the CAS domain; see below.
    output wire       stat_zp_tog,      // zero-page/stack traffic, timed in the slow domain
    output wire       stat_addr_stuck,
    output wire       stat_data_stuck,
    output wire       stat_wr_seen,
    // --- SPI flash port: field firmware update over the DRAM bus ---
    // ⚠ THESE ARE THE CONFIGURATION PINS, REUSED. The iCE40 loads itself from
    // this flash and then releases them, so the fabric can drive the same flash
    // afterwards. No copper changes -- the nets already exist.
    output wire       spi_sck,
    output wire       spi_mosi,
    output wire       spi_cs_n,
    output wire       spi_unlocked
);

    // -----------------------------------------------------------------------
    // Power-on reset
    // -----------------------------------------------------------------------
    reg [3:0] por_cnt = 4'd0;
    wire      por_done = por_cnt[3];

    // ⚠ A PRIVATE COPY FOR THE SELF-TEST, and the point is placement, not logic.
    // `por_done` fans out to the read driver, the write window, the status pins
    // AND the BIST state machine, which sit in different parts of the die -- so
    // it arrives at the furthest of them down a long wire. Measured, that wire
    // was the FIRST HOP of the critical path on four of eight seeds
    // (st_por_done -> st, -> idx, -> bist_ok.CEN), each about 70% routing.
    //
    // It is a level that goes high sixteen clocks after configuration and never
    // changes again, so a delayed duplicate is indistinguishable -- and being a
    // FLIP-FLOP rather than a gate, it is one the placer may put next to the
    // state machine and the synthesiser will not fold back into the original.
    //
    // ⚠ NOT A GATE. An earlier attempt shortened a different long wire by adding
    // a LUT in front of it and cost 4.8 MHz: the extra level bought more than
    // the route saved. This adds no levels to anything.
    reg por_done_bist = 1'b0;
    // ⚠ BIST RUNS AT HALF SPEED, AND THIS IS THE ROOT-CAUSE FIX FOR ERRATA F-9.
    // F-9 has said since 2026-08-29 that "the whole design's Fmax is set by
    // logic with no timing requirement at all", and every fix since -- moving
    // the comparator, the armed one-shot, the private por_done, registering the
    // SPRAM port -- has rearranged things AROUND the self-test rather than
    // taking it off the fast clock. Carl, 2026-09-01: "if BIST is the root cause
    // then it makes sense to fix that, as any other fix is just a workaround."
    //
    // BIST walks 64K once, at power-on, inside the C64's 516 ms reset, and
    // NOTHING WAITS ON IT. At clk/2 it takes twice as long and its next-state
    // logic gets twice as long to settle. ⚠ A CLOCK ENABLE WOULD NOT DO: the
    // logic would still have to settle in one fast period. It has to be a real
    // clock for the timing analyser to give it a real budget.
    // ⚠ AND nextpnr CANNOT BE TOLD INSTEAD: `set_multicycle_path` is rejected
    // outright -- "ERROR: Unsupported SDC command" -- so the relaxation has to
    // be structural.
    (* keep *) reg clk_bist = 1'b0;
    always @(posedge clk) clk_bist <= ~clk_bist;

    always @(posedge clk_bist) por_done_bist <= por_done;
    always @(posedge clk)
        if (!por_done) por_cnt <= por_cnt + 4'd1;

    // -----------------------------------------------------------------------
    // §5.5.1  Edge-triggered capture — clocked by RAS/CAS themselves
    // -----------------------------------------------------------------------
    reg [7:0] row = 8'd0;
    always @(negedge ras_n)
        row <= ma;                       // tRAH = 20 ns; captured at the edge

    reg [7:0] col   = 8'd0;
    reg [7:0] din_l = 8'd0;
    reg       we_l  = 1'b1;
    always @(negedge cas_n) begin
        col   <= ma;                     // tCAH = 25 ns
        din_l <= din;                    // tDH  = 30 ns — early write (§3.4)
        we_l  <= we_n;                   // WE state at CAS falling decides the cycle
    end

    wire [15:0] bus_addr = {row, col};

    // -----------------------------------------------------------------------
    // Stuck-line detection.
    //
    // ⚠ ALL OF IT IN THE CAS DOMAIN, AND THE ANSWER IS TWO BITS WIDE. The first
    // version accumulated the row half on RAS and the column half on CAS, then
    // shipped 48 raw bits to SB_LFOSC to be evaluated. That cost 2.5 MHz of mean
    // Fmax -- not in logic depth but in 48 signals crossing the die. `row` is
    // captured at RAS and is stable by the time CAS falls, so the WHOLE 16-bit
    // address can be accumulated here, evaluated here, and leave as one bit.
    //
    // The CAS domain routes at 251 MHz against a ~1 MHz bus. It is free; the
    // crossing was not.
    //
    // A healthy line goes both high and low over millions of accesses. One that
    // only ever does one is stuck -- a failed 74LS257 address multiplexer
    // (U13/U25), a broken trace, or a cold joint. Those stop a C64 booting and
    // are miserable to find with a scope.
    reg [15:0] a_hi = 16'h0000, a_lo = 16'h0000;
    reg [7:0]  d_hi = 8'h00,    d_lo = 8'h00;
    always @(negedge cas_n) begin
        a_hi <= a_hi | {row, ma};
        a_lo <= a_lo | ~{row, ma};
        // ⚠ DATA ONLY ON WRITES, when the C64 drives the bus. On a read WE drive
        // it, and a "stuck" line would just be this board repeating itself.
        if (!we_n) begin
            d_hi <= d_hi | din;
            d_lo <= d_lo | ~din;
        end
    end

    // -----------------------------------------------------------------------
    // ⚠ SHORTED ADDRESS LINES -- A SOLDER BRIDGE, WHICH THE STUCK DETECTOR
    // CANNOT SEE. Two bridged lines both toggle happily; they are simply always
    // EQUAL, so `a_hi & a_lo` is all-ones for both and nothing is reported. It
    // is a classic rework fault on a hand-soldered plug and it presents as
    // address aliasing -- which README §5.4 names as the most likely failure
    // mode of a multiplexed address latch.
    //
    // 28 sticky bits, one per unordered pair, each asking "have these two EVER
    // differed". In the CAS domain, so free. `pair_ok` accumulates; a pair that
    // never differs after real traffic is bridged.
    // ⚠ AN 8x8 MATRIX AND CONTINUOUS ASSIGNS, NOT `always @*` OVER A PACKED
    // VECTOR. The first version kept 28 pair bits and derived ma_short in an
    // `always @*` that indexed them with a LOOP VARIABLE. Sensitivity inference
    // does not reliably see a variable index, the block never re-evaluated, and
    // ma_short stayed zero -- so a deliberately bridged bus reported "CPU not
    // executing" instead. The testbench caught it; nothing in the RTL would have.
    reg [7:0] pair_seen [0:7];      // pair_seen[i][j]: lines i and j have differed
    reg       any_diff = 1'b0;
    integer pi, pj;
    initial for (pi = 0; pi < 8; pi = pi + 1) pair_seen[pi] = 8'h00;
    always @(negedge cas_n) begin
        for (pi = 0; pi < 8; pi = pi + 1)
            for (pj = 0; pj < 8; pj = pj + 1)
                if (ma[pi] != ma[pj]) pair_seen[pi][pj] <= 1'b1;
        if (|ma && ~&ma) any_diff <= 1'b1;    // the bus has carried real traffic
    end

    // A line is bridged if some OTHER line has never differed from it. The
    // self-pair never differs, so it is masked out.
    wire [7:0] ma_short;
    genvar gs;
    generate
        for (gs = 0; gs < 8; gs = gs + 1) begin : g_short
            assign ma_short[gs] = ~&(pair_seen[gs] | (8'h01 << gs));
        end
    endgenerate

    // ⚠ RELATIVE GATE, SAME AS THE STUCK ONE. Before the machine has done real
    // work no pair has differed and EVERY line looks bridged.
    wire addr_short_valid = any_diff;

    // -----------------------------------------------------------------------
    // ⚠ IS THE CPU EXECUTING, OR IS ONLY THE VIC ALIVE? README §5.4 rates this
    // "Good" and it has never been built: "zero-page and stack traffic implies
    // the CPU is executing; its absence alongside continuing VIC traffic
    // separates a dead CPU from a dead machine."
    //
    // That distinction is the difference between two completely different
    // repairs, and DIAG code 4 ("no host") currently collapses them: a machine
    // with a dead CPU still shows RAS activity, because the VIC keeps fetching
    // and refreshing, so it does NOT read as silent.
    //
    // Rows 0 and 1 are $0000-$01FF -- zero page and the stack. The 6502 touches
    // them constantly and cannot execute without them. ⚠ THE VIC ESSENTIALLY
    // NEVER DOES: its fetches are screen ($0400), bitmap, character data and
    // sprite pointers, and refresh reads $3fff DOWNWARD (§2.5) -- all far above
    // row 1. A machine configured with its screen in page 0 would defeat this,
    // and that machine does not boot anyway.
    //
    // Saturating, not sticky: a CPU that stops must be seen to stop. ~65k CAS
    // cycles is ~65 ms at the C64's ~1 MHz -- far longer than any legitimate gap
    // in zero-page traffic, and far shorter than a human waits.
    // ⚠ A TOGGLE, NOT A TIMER, AND THE TIMER LIVES ON THE 10 kHz CLOCK.
    // The first version counted 65k CAS cycles HERE, in the CAS domain. That
    // domain has 251 MHz of headroom so the depth was free -- but the 16 flops
    // were not: measured over 24 seeds it cost 3.34 MHz (5.3 sigma) by
    // CONGESTION, the failure mode ERRATA F-9 names. Exactly the same shape as
    // the stuck-line evaluation, which cost 2.5 MHz for 48 signals crossing a
    // die that is 13% full.
    // ⚠ THE PROJECT ALREADY HAD THE ANSWER: host_active times RAS in the LFOSC
    // domain from a toggle, and the 10 kHz domain is free. One flop leaves here;
    // the timing happens where timing is free. Third time this lesson has paid.
    reg zp_tog = 1'b0;
    always @(negedge cas_n)
        if (row[7:1] == 7'd0) zp_tog <= ~zp_tog;    // rows 0 and 1: ZP and stack

    wire [15:0] a_stuck   = ~(a_hi & a_lo);
    wire [7:0]  dat_stuck = ~(d_hi & d_lo);
    // ⚠ A STUCK *MULTIPLEXED* LINE SHOWS IN BOTH PHASES. MA0-MA7 are shared by
    // the row and column halves, so a dead mux output or broken trace is stuck
    // in BOTH. One phase alone puts the fault upstream, on one of the two
    // address inputs feeding the multiplexer -- a different repair entirely.
    wire [7:0]  ma_stuck  = a_stuck[15:8] & a_stuck[7:0];

    // ⚠ THE GATE IS RELATIVE, NOT A TIMER. Accumulators start empty, so before
    // the machine has done real work EVERY line reads as never-toggled and the
    // board would report a stuck address line on every power-up -- the wrapper
    // tests caught exactly that. A timer would have to be tuned, and the
    // simulated LFOSC runs fast, which is the trap that gave DIAG a seven-minute
    // blink. So: only claim a line is stuck when at least one OTHER line
    // demonstrably toggles. All-stuck means no traffic yet, and a machine with a
    // wholly dead address bus is not running -- that is code 4's job.
    assign stat_zp_tog     = zp_tog;
    assign stat_addr_stuck = (|(~ma_stuck))  && (|ma_stuck);
    assign stat_data_stuck = (|(~dat_stuck)) && (|dat_stuck);

    // -----------------------------------------------------------------------
    // WHICH line is stuck -- encoded HERE, in the CAS domain, on purpose.
    //
    // ⚠ THIS WAS DECLINED ONCE, AT -5.8 MHz, AND THE REASON WAS THE PLACE, NOT
    // THE FEATURE. That attempt synchronised the 48 ACCUMULATOR BITS into the
    // 48 MHz domain and priority-encoded them there, then converted a line
    // number to a digit and muxed it into the message. Three expensive things,
    // none of them necessary:
    //   - the accumulators are ALREADY reduced to 16 bits here (ma_stuck,
    //     dat_stuck), so 48 bits never needed to cross;
    //   - this domain is clocked by CAS and routes at 251 MHz against a ~1 MHz
    //     bus, so the encoder is free HERE and expensive THERE;
    //   - and the digit does not need converting at all if the sentence is
    //     pre-rendered in EBR, which is the one resource this design has spare.
    // What crosses is FIVE BITS naming a ROM slot, and it is static once a
    // fault exists.
    //
    // ⚠ THE ADDITIONS ARE ELABORATION-TIME CONSTANTS. `5'd2 + fi` inside an
    // unrolled loop is folded by the synthesiser; there is no adder here.
    // Lowest line wins: the loop runs downwards so the last assignment sticks.
    // Address outranks data -- a dead address line explains a data symptom, and
    // naming the consequence sends a repairer to the wrong end of the board.
    // ⚠ PRIORITY IS BY WHAT EXPLAINS WHAT, not by severity. A stuck address line
    // explains a data symptom and a silent CPU; naming a consequence sends the
    // repairer to the wrong end of the board. Last assignment wins, so the list
    // runs from least to most explanatory.
    //   26      CPU not executing while the VIC still runs
    //   18-25   MAn shorted to another line
    //   10-17   Dn stuck
    //    2-9    MAn stuck
    reg [5:0] fault_r = 6'd0;
    integer fi;
    always @(negedge cas_n) begin
        fault_r <= 6'd0;
        if (cpu_silent)            fault_r <= 6'd26;
        if (bus_mature && addr_short_valid)
            for (fi = 7; fi >= 0; fi = fi - 1)
                if (ma_short[fi])  fault_r <= 6'd18 + fi[5:0];
        if (bus_mature && stat_data_stuck)
            for (fi = 7; fi >= 0; fi = fi - 1)
                if (dat_stuck[fi]) fault_r <= 6'd10 + fi[5:0];
        if (bus_mature && stat_addr_stuck)
            for (fi = 7; fi >= 0; fi = fi - 1)
                if (ma_stuck[fi])  fault_r <= 6'd2 + fi[5:0];
    end

    // Two flops into the system clock. The value stops moving once a line is
    // stuck, so this is a level crossing, not a data handshake.
    reg [5:0] fault_s0 = 6'd0, fault_tail = 6'd0;
    always @(posedge clk) begin
        fault_s0   <= fault_r;
        fault_tail <= fault_s0;
    end

    // -----------------------------------------------------------------------
    // Cross into the clock domain. Safe: the values above are already static
    // by the time these edges are observed.
    // -----------------------------------------------------------------------
    reg [2:0] cas_q = 3'b111;
    always @(posedge clk) cas_q <= {cas_q[1:0], cas_n};
    wire cas_falling = (cas_q[2:1] == 2'b10);
    wire cas_rising  = (cas_q[2:1] == 2'b01);

    // -----------------------------------------------------------------------
    // Memory port — arbitrated between the bus path and the BIST engine
    // -----------------------------------------------------------------------

    // The bus read path does NOT wait for CAS to be synchronised. {row,col} is
    // already valid the instant CAS falls (captured on the edge itself), so the
    // SPRAM is simply addressed continuously and clocked every cycle: DATAOUT
    // tracks the address with a fixed one-clock latency and no edge detection
    // in the way. Only WRITES need the synchroniser, to produce a single WREN
    // pulse — and writes have no tight deadline, the next access is a half
    // cycle away.
    wire wr_pulse = cas_falling && !we_l;

    // ⚠ THREE SOURCES NOW, AND THE THIRD IS ON THE CRITICAL PATH. BIST and the
    // screen writer never overlap, but this mux sits in front of the SPRAM
    // address, which ERRATA F-9 identifies as the path that already costs 69%
    // routing. THIS IS THE THING THE BRANCH EXISTS TO MEASURE. If it is too
    // expensive, the cheaper shape is to share BIST's counter rather than mux
    // against it -- do not assume, sweep.
    // ⚠ THE BUS SIGNALS TAKE THE FIRST MUX LEVEL. THE INTERNAL ONES QUEUE.
    //
    // Nesting the writer inside the bus mux -- `bist ? .. : (msg ? .. : bus)` --
    // put `wr_pulse` behind TWO levels, and nextpnr's critical path went
    // straight through it: we_n pad -> wr_pulse -> u_msg.we -> mem_we -> SPRAM
    // WREN, 17.77 ns. Measured 0/8 seeds combinational, 2/8 with the writer's
    // address registered. The mux was never the problem; its ORDER was.
    //
    // BIST and the writer are mutually exclusive and BOTH have slack, so they
    // resolve against each other FIRST and present a single internal port to
    // the bus mux. `bus_addr`, `din_l` and `wr_pulse` are then exactly one level
    // from the SPRAM, which is where they were before this feature existed.
    //
    // ⚠ NOT REGISTERED, DELIBERATELY. Selecting a clock earlier collapses this
    // further, but it delays the SPRAM address by a clock and BIST's read
    // pipeline is timed to the undelayed one -- it compared against stale data
    // and test_bist_holds_reset_then_passes caught it. BIST decides whether the
    // board calls ITSELF faulty; it is not retuned to buy MHz for a lamp.
    // ⚠ `msg_we` IS IN THE SELECT, AND LEAVING IT OUT DROPPED THE LAST BYTE.
    // The writer's `we` is registered, so it asserts one clock AFTER `run` has
    // already gone low on the final byte. With the select keyed on `run` alone
    // the mux had switched back to the bus for exactly that cycle and the
    // 200th write went nowhere -- screen code $00, which the VIC draws as a
    // stray "@" at the end of the message.
    // ⚠ THE UNIT TESTS PASSED THROUGHOUT. They watch the writer's own pins,
    // which emitted all 200 bytes correctly. Only reading the bytes back OUT of
    // the RAM, the way the VIC fetches them, showed one had not arrived.
    // ⚠ ONE SIGNAL SAYS "THE WRITER OWNS THE PORT", AND EVERY LEG USES IT.
    // Putting `msg_we` in the SELECT but leaving the address mux on `msg_run`
    // sent that trailing write to BIST's address instead of the screen -- a
    // stray byte into whatever `idx` happened to hold. The guard test caught it
    // immediately; a half-applied fix is worse than the bug it replaces.
    // ⚠ `msg_run` IS A FLOP OUTPUT AND MUST STAY ONE. It was briefly written as
    // `msg_run | msg_we` to cover the trailing write strobe -- correct, and it
    // cost 3.9 MHz, because that OR lands in front of the SPRAM ADDRESS mux
    // (54.42 mean / 0 of 8, against 58.34 / 6 of 8). screen_msg now holds `run`
    // asserted for that extra clock itself, which is one flip-flop nowhere near
    // this path. Do not reintroduce the OR here.
    // ⚠ THE SCREEN WRITER AND THE FLASH PORT SHARE ONE SLOT, and they cannot
    // collide: the writer only paints after THREE SECONDS WITHOUT A WRITE, and
    // the flash port only acts ON a write. A machine cannot be both silent and
    // talking. Resolving them against each other first keeps the bus-facing mux
    // exactly as wide as it was -- the ordering lesson from the screen writer,
    // which cost 2.5 MHz when it was got wrong.
    // ⚠ THE WRITE SLOT IS THE SCREEN WRITER'S ALONE AGAIN. The flash port used to
    // share it, to hand MISO back to the C64, and that readback was what pushed
    // the design under the gate. Without it the port writes nothing to RAM and
    // this mux is exactly as wide as it was before the feature existed.
    // ⚠ DECLARED HERE ONLY TO BE ABOVE FIRST USE, AND THAT IS THE POINT.
    // yosys accepts a forward reference; Icarus does not. These sat below their
    // first use, so THE SIMULATION HAD NOT BUILT SINCE 2026-09-02 -- the flash
    // port, the diag codes and the maturity gate all went in UNSIMULATED and
    // nothing said so, because synthesis stayed happy. A gate that cannot run
    // is not a gate. Keep every declaration in this file above its first use.
    // ⚠ THE BUS IS NOW THE ONLY MASTER OF THIS MEMORY, AND THAT IS THE POINT.
    // BIST and the screen writer are gone (Carl, 2026-09-05: the screen
    // diagnostics cost more than they were worth, and BIST tested SPRAM inside a
    // vendor-tested FPGA -- the least likely thing to fail -- while only working
    // on a bench with a programmer a repairer will not have). With them go the
    // arbitration mux, the registered internal port, and every scar recorded
    // against them: "3.9 MHz for an OR, 2.5 for a mux ordering, 4.4 for a bigger
    // message ROM". The SPRAM's address, data and write-enable are now ONE level
    // from the bus latches, which is where they were before any of it existed.
    //
    // ⚠ THIS IS THE HEADROOM THE FIELD UPDATER NEEDS. spi_port.v records that
    // handing MISO back to the C64 measured 0 of 8 seeds, best 57.07 against the
    // 57.6 gate -- and what it lost to was this mux. Verification of an update
    // was unaffordable because of features that have now been removed.
    // ⚠ THIS REGISTER SURVIVED THE BIST REMOVAL BUT ITS ASSIGNMENT DID NOT, and
    // nothing failed loudly. `rdata_r` is the delayed copy of the SPRAM output
    // that the CONTENTION detector compares against (`din_q ^ dout_q`), so with
    // it stuck at 8'h00 every non-zero byte read on the bus looked like a fight:
    // the board reported CODE_FIGHT (3+2) in a perfectly healthy machine.
    // Reads themselves were unaffected -- `dout` is `mem_rdata` directly -- which
    // is exactly why the suite stayed green and only the hardware complained.
    reg  [7:0]  rdata_r = 8'h00;              // SPRAM read pipeline register
    wire        spi_report;                   // unused: screen writer removed
    wire [7:0]  spi_rdbyte;                   // last byte shifted in from the flash

    wire [15:0] mem_addr  = bus_addr;
    wire [7:0]  mem_wdata = din_l;
    wire        mem_we    = wr_pulse;
    wire        mem_req   = 1'b1;
    wire [7:0]  mem_rdata;
    // ⚠ DECLARED ABOVE, ASSIGNED HERE, because `mem_rdata` does not exist yet
    // where `rdata_r` is declared. Keep declarations above first use.
    // ⚠ TRACK `dout`, NOT `mem_rdata`. This register is the contention
    // detector's copy of WHAT WE DROVE, and since MISO landed `dout` is
    // sometimes `spi_rdbyte` instead of the SPRAM output. Comparing the bus
    // against `mem_rdata` then disagrees BY CONSTRUCTION on every port read, and
    // `fight_r` is sticky -- one such read latched CODE_FIGHT (3+2) for good on
    // a healthy machine. Reported from the bench 2026-09-06.
    // The old note here said "`dout` IS `mem_rdata`, so reuse it". That was true
    // until the readback existed. A detector must compare against the value that
    // actually reached the pins, not the one that used to.
    always @(posedge clk) rdata_r <= dout;

    // -----------------------------------------------------------------------
    // §5.2  Storage: four SB_SPRAM256KA as 64K x 16, only the low byte wired.
    //       addr[15:14] selects the block, addr[13:0] indexes it.
    //       MASKWREN = 4'b0011 writes DATAIN[7:0] only.
    // -----------------------------------------------------------------------
    // ⚠ TWO BLOCKS OF 16K x 16, NOT FOUR WITH HALF OF EACH WASTED.
    //
    // This held 64 KB as four SB_SPRAM256KA with only DATAIN[7:0] wired and
    // MASKWREN fixed at 4'b0011 -- the upper byte of every word unused. That is
    // 64 KB of silicon thrown away, and worse, it is FOUR DISTANT DESTINATIONS
    // instead of two.
    //
    // ⚠ THE COST WAS ROUTING, AND IT WAS MEASURED. The SPRAM blocks sit at the
    // die edges (a critical path ran (10,3) -> (25,0)) while the logic clusters
    // around x=5..15. `mem_addr[13:0]`, `mem_wdata[7:0]` and `mem_we` -- 23
    // signals -- had to reach all four. Every path in the design was ~70%
    // routing, and every attempt to shorten one by adding or removing LOGIC
    // moved it sideways: per-block WREN cost 4.8 MHz, registering the write
    // pulse cost 4.1. The destinations were the problem, not the logic.
    //
    // Packing two bytes per word halves them:
    //   word address = A[14:1], block = A[15], byte within the word = A[0]
    //   MASKWREN picks the half; DATAIN carries the byte in both halves so the
    //   same eight bits serve either.
    //
    // ⚠ THE READ MUX IS NO WIDER THAN IT WAS. Four blocks of one byte and two
    // blocks of two bytes are both a 4-to-1 selection; only the fanout changes.
    wire [15:0] spram_dout [0:1];
    reg         blk_sel_r  = 1'b0;
    reg         byte_sel_r = 1'b0;
    genvar i;
    generate
        for (i = 0; i < 2; i = i + 1) begin : spram_blk
            wire sel = mem_req && (mem_addr[15] == i[0]);
            SB_SPRAM256KA u_spram (
                .ADDRESS    (mem_addr[14:1]),
                .DATAIN     ({mem_wdata, mem_wdata}),
                // ⚠ DYNAMIC, NOT CONSTANT. A[0] chooses which byte of the word
                // is written; the other half is masked and keeps its contents.
                .MASKWREN   (mem_addr[0] ? 4'b1100 : 4'b0011),
                .WREN       (mem_we),
                .CHIPSELECT (sel),
                .CLOCK      (clk),
                .STANDBY    (1'b0),
                .SLEEP      (1'b0),
                .POWEROFF   (1'b1),      // active low: 1 = powered
                .DATAOUT    (spram_dout[i])
            );
        end
    endgenerate

    // ⚠ BOTH SELECTS ARE REGISTERED, for the same reason the block select always
    // was: SPRAM DATAOUT arrives one clock after the address, so the thing that
    // picks between the outputs must be delayed to match.
    always @(posedge clk)
        if (mem_req) begin
            blk_sel_r  <= mem_addr[15];
            byte_sel_r <= mem_addr[0];
        end

    assign mem_rdata = byte_sel_r ? spram_dout[blk_sel_r][15:8]
                                  : spram_dout[blk_sel_r][7:0];

    // -----------------------------------------------------------------------
    // Read path — combinational from the continuously-read SPRAM output.
    // Latency to valid data is one clock after the address changes, i.e. one
    // clock after CAS falls, plus phase uncertainty: <= 2 clock periods.
    // -----------------------------------------------------------------------
    // `dout` is assigned below, beside port_rd -- see the note there.

    // §5.5 / T-2. Two clock periods of delay before enabling the driver, so we
    // never present the previous cycle's data; the SPRAM output is valid by
    // then. Release is ASYNCHRONOUS through the raw CAS and WE, so turn-off is
    // a gate delay rather than a synchroniser round trip.
    // por_done is part of the term (R2, safety audit 2026-08-10). Without it the
    // driver can enable during the first 16 clocks after configuration and put
    // un-initialised SPRAM contents on the bus. Not contention -- no other
    // device drives a RAM read -- but it is wrong data, and the cost of the
    // term is one LUT input.
    assign dout_oe = por_done && !cas_q[1] && !cas_n && we_n;

    // -----------------------------------------------------------------------
    // SPI flash port -- see rtl/spi_port.v. The C64 bit-bangs the flash through
    // a single RAM address; the FPGA holds no protocol at all.
    //
    // ⚠ PORT_ADDR IS IN THE $C000 FREE BLOCK, which neither BASIC nor the
    // KERNAL uses. The updater .prg reserves the one byte and nothing else has
    // to know about it.
    localparam [15:0] PORT_ADDR = 16'hCF00;

    // ⚠ THE ADDRESS IS DECODED IN THE STROBE DOMAINS, NOT AT 48 MHz. A 16-bit
    // comparator on `bus_addr` hangs sixteen more loads on the net that feeds
    // the SPRAM address -- the same fanout mistake that cost the eight-bit
    // contention detector 3.3 MHz. The row half is already latched by the time
    // CAS falls, so both halves can be compared where they are captured, in
    // domains that route at 251 MHz against a ~1 MHz bus, and arrive here as two
    // flop outputs.
    // ⚠ DECODED WHERE THE ADDRESS IS CAPTURED. The row half is latched at RAS and
    // is stable by the time CAS falls, so both halves are compared in the
    // domains that hold them and the 48 MHz clock never sees a 16-bit
    // comparator hung on the SPRAM address net.
    reg row_hit = 1'b0;
    // ⚠⚠ THE C64 PUTS A0-A7 ON THE ROW AND A8-A15 ON THE COLUMN. The obvious
    // split -- high byte as row, low byte as column -- is the wrong way round
    // for this machine, and it meant the port answered to bus row $CF / column
    // $00, i.e. CPU address $00CF. $CF00 never reached it, so `sel` NEVER FIRED:
    // no key, no unlock, no erase, no write, and no way to tell, because the
    // updater is open-loop. Two full field updates reported success having
    // written nothing; both slots verified afterwards to still hold the old
    // image, unerased.
    // ⚠ THE RAM IS UNAFFECTED AND THAT IS WHY THIS SURVIVED. bus_addr = {row,col}
    // is used consistently for reads and writes, so a permuted address space is
    // still a perfectly correct memory. Only an ABSOLUTE decode exposes the
    // mapping -- and this port is the only absolute decode in the design.
    // ⚠ AND THE TESTBENCH SHARES THE MISTAKE: test_c64ram.py's dram_cycle does
    // `row = addr >> 8`, so RTL and tests agree with each other and disagree
    // with the machine. Two derived artefacts agreeing proves nothing.
    always @(negedge ras_n) row_hit <= (ma == PORT_ADDR[7:0]);

    // ⚠ `sel` IS COMBINATIONAL AND CONSUMED ON THIS SAME EDGE, inside the port's
    // own always block -- `ma`, `din` and `we_n` are all valid at CAS falling,
    // which is exactly why the capture registers above use that edge too.
    wire sel = row_hit && (ma == PORT_ADDR[15:8]) && !we_n;

    // ⚠ A READ OF THE PORT ADDRESS RETURNS THE FLASH, NOT THE RAM -- this is the
    // readback the field updater has never had. It is one mux on the critical
    // read path (CAS in, two synchronisers, an SPRAM read and out against the
    // 4164's tCAC), the path this design guards most jealously, and it is
    // affordable only because BIST and the screen writer are gone.
    // MEASURE IT, do not assume it: syn/synth.sh's gate is the arbiter.
    // ⚠ Declared HERE, beside `sel`, because row_hit and PORT_ADDR are declared
    // here -- `dout` is assigned earlier in the file and forward references do
    // not elaborate. Third time tonight.
    // ⚠ WRITES to PORT_ADDR still reach RAM as well as the port; only READS are
    // diverted, and only from the one address the port already owns.
    // ⚠⚠ GATED ON `spi_unlocked`, AND WITHOUT THAT TERM $CF00 IS NOT MEMORY.
    // This diversion used to be unconditional. The WRITE side of this port is
    // defended twice -- sixteen key bytes in order, and J13 -- but the READ
    // side was defended by nothing at all, so on EVERY shipped board (J13 out,
    // `rdbyte` therefore never loadable) a read of $CF00 returned its power-on
    // $00 whatever the machine had stored there. One byte of the $C000 block
    // silently was not RAM.
    //
    // ⚠ AND $C000-$CFFF IS WHERE MACHINE CODE LIVES. DEFERRED 14 says exactly
    // that -- about the write side, while reasoning about accidental POKEs --
    // and the read side sat beside it untouched. Measured 2026-09-11: the
    // Performers demo `image1.d64` reads $CF00 from an unrolled zero-page
    // block-copy (`LDA ($C4),Y` at $00D4, ROMs banked out) and crashes on Rev B
    // while running on VICE and on an SRAM board.
    //
    // ⚠ `unlocked` IMPLIES `enable`: spi_port only ever sets it inside
    // `sel && enable`, so one term restores $CF00 as ordinary RAM on every
    // machine that has not typed the key, and the updater -- which unlocks
    // before it reads anything back -- keeps its readback untouched.
    // ⚠ IT IS ONE MORE INPUT ON THE LUT DRIVING `dout`'s MUX SELECT, which is
    // the read path this design guards most jealously. syn/synth.sh's gate is
    // the arbiter; the seed was re-swept for this change, see below.
    // ⚠ sim/test_c64ram_portram.py IS THE REGRESSION, and it only fails with
    // scramble=False -- the live-`ma` dependency means the testbench's own
    // garbage-on-MA feature hides the fault. Read that file before touching this.
    wire port_rd = row_hit && (ma == PORT_ADDR[15:8]) && we_n && spi_unlocked;
    assign dout = port_rd ? spi_rdbyte : mem_rdata;


    spi_port u_spi (
        .cas_n    (cas_n),
        .por_done (por_done),
        .sel      (sel),
        .wdata    (din),
        .unlocked (spi_unlocked),
        .report   (spi_report),
        .enable   (!prog_req_n),
        .sck      (spi_sck),
        .mosi     (spi_mosi),
        .cs_n     (spi_cs_n),
        .miso     (spi_miso),
        .rdbyte   (spi_rdbyte)
    );

    // screen_msg removed -- see the note above the memory port.

    // -----------------------------------------------------------------------
    // Data-bus contention detection.  ⚠ READ README section 9 BEFORE EDITING.
    //
    // This was built and reverted once (2026-08-25) and rebuilt wrongly once
    // (2026-08-30) before this shape was measured. Six architectures, eight
    // seeds each, against the 57.6 MHz gate:
    //
    //   baseline, no detector                      57.64 mean   3/8
    //   live 8-bit compare, CAS domain             54.57        0/8
    //   registered operands, 8-bit                 56.30        2/6
    //   registered operands + registered window    56.05        2/6
    //   registered operands, ONE FIXED BIT         57.55        4/8   <- this
    //   registered, ROTATING bit via CAS counter   54.69        0/8
    //
    // ⚠ THE COST IS THE OPERANDS, NOT THE CLOCK DOMAIN. Comparing the LIVE
    // `dout` hangs an XOR tree off `mem_rdata` -- the SPRAM output on the
    // critical read path -- and costs 3.1 MHz. Comparing REGISTERED copies
    // costs 0.09 MHz, inside seed noise. Moving the flip-flop to another clock
    // domain does nothing on its own: a domain is a timing reference, not a
    // container. Only fanout and logic depth are real.
    //
    // ⚠ AND THE CLEVER VERSION WAS THE WORST. Rotating which bit is watched,
    // from a counter clocked free off CAS, gives full coverage at one bit's
    // cost and is obviously right. It measured WORSE than the naive 8-bit
    // version: an 8:1 mux costs more than the XOR tree it replaces.
    //
    // ⚠ WHAT ONE BIT DOES AND DOES NOT CATCH. It catches a FIGHT -- another
    // device driving the data bus -- whenever that device's D0 differs from
    // ours, roughly half of reads. The flag is STICKY and the machine performs
    // ~500,000 reads a second, so any PERSISTENT contention is caught within
    // microseconds. It does NOT see a stuck line on D1-D7; that is diag_top's
    // and pinwalk_top's job, and they exist.
    //
    // Clocked on the RISING edge of the C64's own CAS: a flip-flop captures its
    // input as it was just BEFORE the edge, i.e. while this module was still
    // driving. `dout_oe` cannot be the gate because its `!cas_n` term falls at
    // exactly that edge -- a race -- so the window is dout_oe's other terms,
    // all stable across it.
    // ⚠ ALL EIGHT BITS, RE-MEASURED 2026-08-30. The first attempt at a wide
    // detector compared LIVE `dout` -- an XOR tree hanging off `mem_rdata`, on
    // the SPRAM read path -- and cost 3.1 MHz, so it was cut to one bit. That
    // was the right call about the wrong thing: the width was never the
    // problem, the OPERANDS were. Registered copies are off the read path
    // entirely, and the screen-writer work showed the same lesson twice more.
    // Eight bits catches a fight on ANY line instead of roughly half of them,
    // and tells us WHICH -- which is a repair lead rather than an error light.
    // ⚠ REUSE `rdata_r`; DO NOT REGISTER `dout` AGAIN. A private 8-bit copy of
    // `dout` measured 54.75 mean and 0 of 8 seeds -- 3.3 MHz -- and the XOR tree
    // was not the reason. `dout` IS `mem_rdata`, the SPRAM output on the
    // critical read path, and eight new register loads on that net is what cost
    // the megahertz. FANOUT, not width, and not logic depth.
    //
    // `rdata_r` is already `mem_rdata` delayed one clock, kept for BIST's
    // comparator and clocked unconditionally, so it is EXACTLY the `dout_q` this
    // wanted -- at zero additional load. Only `din` needs registering.
    reg [7:0] din_q = 8'h00;
    always @(posedge clk) din_q <= din;
    wire [7:0] dout_q = rdata_r;
    wire drive_window = por_done && !cas_q[1] && we_n;
    // ⚠ STICKY PER BIT. A fight that has stopped is still worth reporting, and
    // knowing it was D3 every time is worth more than knowing it happened.
    reg [7:0] fight_r = 8'h00;
    always @(posedge cas_n)
        if (drive_window) fight_r <= fight_r | (din_q ^ dout_q);
    wire contention_r = |fight_r;

    // -----------------------------------------------------------------------
    // §5.8  Reset hold — now only "not configured".
    // ⚠ THE SELF-TEST TERMS ARE GONE WITH THE SELF-TEST. It never reached
    // anything in any case: reset_hold_n terminates at R11 and TP1, and a 4164
    // socket has no reset pin (audit C2, 2026-08-11).
    // -----------------------------------------------------------------------
    wire hold = !por_done;
    assign reset_hold_n = hold ? 1'b0 : 1'bz;   // open drain

    // -----------------------------------------------------------------------
    // §5.9  Indicators
    // -----------------------------------------------------------------------
    // ⚠ SPLIT DELIBERATELY. As one 21-bit down-counter this was a 21-bit borrow
    // chain AND a 21-input OR reduction, and the comment in §5.6 above records
    // it going critical once already (act_cnt -> drive_window). A prescaler and
    // a short counter hold the SAME 21 bits of state -- so the LED's timing is
    // unchanged -- but no chain is longer than 14 and the OR is 7 wide.
    // The tick is one LUT off two flops: the prescaler's MSB falling, once per
    // 16384 clocks. 127 ticks is 43.3 ms at 48 MHz and 36.1 ms at 57.6, which
    // is what the single counter gave.
    reg [13:0] act_pre = 14'd0;
    reg        act_msb = 1'b0;
    always @(posedge clk) begin
        act_pre <= act_pre + 14'd1;
        act_msb <= act_pre[13];
    end
    wire act_tick = act_msb && !act_pre[13];

    reg [6:0] act_cnt = 7'd0;        // ~43 ms at 48 MHz, ~36 ms at 57.6
    always @(posedge clk)
        if (cas_falling)                act_cnt <= 7'h7F;
        else if (act_tick && |act_cnt)  act_cnt <= act_cnt - 7'd1;

    assign led_activity = |act_cnt;
    // ⚠ LED3 NO LONGER HAS A SELF-TEST TO REPORT. It is driven by the DIAG code
    // stream in c64ram_top when LED3_CARRIES_DIAG is set, which is how Rev B
    // reports anything at all. Held dark here so the pin has one driver.
    assign led_bist     = 1'b0;

    assign stat_por_done  = por_done;
    assign stat_contention = contention_r;
    // ⚠ DEAD ON PURPOSE -- see the note on spi_unlocked in c64ram_top.v. This
    // says WHICH bits fought; nothing reads it. `fight_r` itself is alive and
    // drives contention_r -> the DIAG fight code, so only the per-bit DETAIL is
    // unused: it is the vestige of per-line fault reporting, which was measured
    // and DECLINED (4.4 MHz, 0 of 8). Removing it was measured too and is not
    // free either. Do not read this as a feature waiting to be connected.
    assign stat_fight_bits = fight_r;

endmodule

`default_nettype wire
