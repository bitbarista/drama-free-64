// ---------------------------------------------------------------------------
// c64ram_top — device-level wrapper for iCE40UP3K-SG48 (or UP5K, pin-identical)
//
// Adds the three things the core cannot express portably:
//   1. the internal 48 MHz oscillator (no PLL, no crystal — EDD §5.4)
//   2. bidirectional data pins, since the CBT bus switches present one set of
//      pins to the socket rather than separate in/out buses (EDD §5.6)
//   3. an open-drain reset-hold output
//
// NOTE ON CDONE (EDD §5.8): CDONE is a dedicated configuration pin and is NOT
// readable from the fabric, so it cannot be an input to the logic.
//
// ⚠ This comment used to describe a "board-level wire-OR" of CDONE and
// RESET_HOLD_N onto the C64 /RESET node. THAT WIRING DOES NOT EXIST and was
// never built -- a 4164 socket has no reset pin. RESET_HOLD_N terminates at
// R11 and TP1, CDONE at R15 and TP2. §5.8 records this (audit C2, 2026-08-11)
// and shows the hold is not needed: the C64's own reset is 47k x 10uF ~= 516 ms
// against ~114 ms of configuration plus BIST, about 4.5x margin.
//
// reset_hold_n is still driven and still brought out to TP1, deliberately, as
// an escape hatch and as a probe point. Do not read it as protecting the
// machine -- this stale comment is what made a dark BIST LED look like a
// held reset during the 2026-08-22 bring-up.
// ---------------------------------------------------------------------------

`default_nettype none

module c64ram_top (
    input  wire       ras_n,        // socket pin 4,  via CBT
    input  wire       cas_n,        // socket pin 15 (CASRAM), via CBT
    input  wire       we_n,         // socket pin 3,  via CBT
    input  wire [7:0] ma,           // socket A0-A7,  via CBT
    inout  wire [7:0] d,            // socket pins 2/14 (tied), via CBT
    input  wire       prog_req_n,
    input  wire       spi_miso,   // J13: programming enable, internal pull-up
    output wire       reset_hold_n, // open drain -> C64 /RESET
    // ⚠ ACTIVE-LOW (ERRATA F-7). The LEDs sit between +3V3 and these pins, so
    // an unconfigured FPGA -- pins high-Z on their internal pull-ups -- leaves
    // them DARK instead of glowing at ~50 uA. The core below keeps active-high
    // semantics; the inversion lives here, at the device boundary, so nothing
    // in c64ram.v or its testbenches changes.
    output wire       led_activity_n, // LED2, active low
    output wire       led_bist_n,     // LED3, active low
    // ⚠ D7 / U1 PIN 31 -- THE REASON REV C EXISTS. ERRATA D-8: LED3 "cannot
    // distinguish 'BIST not requested' from 'BIST failed' -- both are dark",
    // remedy "report on two pins". This is the second pin. Same active-low
    // sense and the same registered path as the other two.
    // ⚠ THE CONFIGURATION SPI PINS, REUSED AS USER I/O AFTER CDONE. The iCE40
    // releases them once configuration completes, which is what lets the board
    // rewrite its own flash. They are already routed -- this adds no copper.
    output wire       spi_sck,
    output wire       spi_mosi,
    // ⚠ D7 / led_diag_n IS GONE, 2026-09-06 -- not left as a spare output.
    // nextpnr refuses an unconstrained IO, and it is right to: a port with no
    // pin is a pin waiting to be assigned by accident. The DIAG codes go to LED3
    // on every revision now; `diag_lamp` is the only consumer.
    output wire       spi_cs_n
);
    parameter LED_ACTIVE_LOW = 1'b1;   // 1 = Rev B (active low), 0 = Rev A

    // "0b00" = 48 MHz (shipping), "0b01" = 24 MHz. §5.4 records 24 MHz as the
    // documented fallback if hardware proves marginal. It is a TESTED fallback
    // as of 2026-08-25 — the whole suite runs green at 41.664 ns — so this is a
    // parameter rather than an RTL edit if the boards ever need it.
    parameter CLKHF_DIV = "0b00";

    // ⚠ ON, AND IT ONLY FITS BECAUSE IT DOES NOT USE THE SYSTEM CLOCK.
    // Built on the 48 MHz clock this failed the 57.6 MHz gate on every one of
    // eight seeds (45-56 MHz) and no flow flag, placer setting or RTL rewrite
    // recovered it -- because ANY logic added to that domain costs ~8 MHz, as
    // one dummy flip-flop did on a chip 6% full. Clocked instead by SB_LFOSC
    // at 10 kHz it costs ~1.4 MHz of mean Fmax and closes: 11 of 23 seeds pass,
    // and the pinned PNR_SEED=12 reaches 60.84 MHz (5.6% margin).
    //
    // ⚠ RE-SWEEP SEEDS AFTER ANY RTL EDIT -- ERRATA F-9. Half the seeds fail,
    // so a build that closes is a build that was MEASURED, not one that was
    // assumed. syn/synth.sh gates at 57.6 and will not emit a slow bitstream.
    // Set to 0 to build without the flash codes. REVC-SPEC.md section 13.
    parameter DIAG_ENABLE = 1'b1;
    // ⚠ FORWARDED SO THE WRAPPER TESTS CAN SHORTEN IT. It was not, so every
    // wrapper simulation ran the FULL 64K self-test while run_diag_top.py's
    // comment claimed "the self-test is shortened". It was not shortened; the
    // parameter simply stopped at this module and the default applied.
    // ⚠ REV B HAS NO D7. Pin 31 is unconnected there, so every flash code --
    // stuck address line, stuck data line, contention, no host, flash unlocked --
    // is computed and has nowhere to appear. This sends the code stream to LED3
    // instead, and NOTHING IS LOST BY DOING SO: CODE_PASS and CODE_FAIL already
    // carry the self-test verdict that LED3 shows steadily, so a Rev B board
    // trades a steady lamp for two blinks and gains the whole fault vocabulary.
    // ⚠ THIS WAS DECLINED AT 8 MHz IN 2026-08 AND THE COST WAS NEVER NECESSARY.
    // That attempt MULTIPLEXED two meanings onto one lamp and needed encode
    // logic to fold them together (SETTLED.md: "Flash codes on LED3, so one lamp
    // carries BIST and a fault", 48.8-56.1 MHz, 0 of 8). There is nothing to
    // multiplex: the code stream already contains the verdict. A parameter
    // chooses the source and the mux folds away at elaboration.
    // ⚠ LED3 ALWAYS CARRIES THE DIAG CODES. This was a parameter because Rev C
    // had a dedicated D7 and Rev B did not, and because sharing LED3 with a
    // flash code had been BUILT AND MEASURED at 48.8-56.1 MHz -- failing the
    // 57.6 MHz gate on all 8 seeds (SETTLED.md). That measurement was taken
    // with BIST and screen_msg in the design. Both were removed on 2026-09-05
    // and this exact configuration now routes at 76.80 MHz, so the reason D7
    // existed no longer holds. Carl's call: keep D3, delete D7, and give every
    // revision the same indicators.
    // ⚠ The same shape as MISO: a feature rejected on a real measurement, where
    // what it was competing against has since gone.
    // ⚠ UPDATE MARKER, FOR PROVING A FIELD UPDATE ACTUALLY TOOK. Nothing else
    // distinguishes a new image from the old one in a machine: BIST never
    // passes there, so D3 is dark either way, and with J13 fitted the diag code
    // is CODE_UNLOCK (1 blink) for BOTH images. With MARKER=1, D3 mirrors bus
    // activity instead -- lit and flickering constantly in a running C64, which
    // cannot be confused with a blink code or with dark.
    // ⚠ TEST FIRMWARE ONLY. Do not ship an image built with this: it destroys
    // the self-test indicator. Default is 0 and must stay 0.
    //   1 = D3 mirrors bus activity (did a field update take?)
    //   2 = D3 shows !prog_req_n -- LIT means the FPGA SEES J13 FITTED.
    //       Nothing else reveals this: `enable` gates spi_port silently, so a
    //       jumper the FPGA cannot see looks exactly like a broken updater.
    parameter [2:0] MARKER = 3'd0;

    // --- 48 MHz internal oscillator -----------------------------------------
    // CLKHF_DIV "0b00" = 48 MHz. Routed Fmax is 59.37 MHz on the pinned seed
    // against a 57.6 MHz requirement (48 MHz + 20%, industrial) -- README 5.4
    // and 5.5.2. The old "51.1 MHz" here predated the read-path rework.
    //
    // ⚠ "0b01" (24 MHz) IS NOT A USABLE FALLBACK, THOUGH IT WAS DOCUMENTED AS
    // ONE. Its "~78 ns of budget" was computed with AVERAGE phase uncertainty
    // while the budget it was compared against uses WORST CASE. Recomputed
    // consistently: two clock periods of 83.3 ns plus ~15 ns of fixed
    // translator and driver delay = ~98 ns against an 85 ns tCAC limit --
    // already non-compliant at nominal, ~119 ns at the -20% corner. Do not
    // reach for the divider if the clock ever needs to move; fix the read path
    // instead (ERRATA F-9).
    wire clk;
    SB_HFOSC #(
        .CLKHF_DIV(CLKHF_DIV)
    ) u_hfosc (
        .CLKHFPU (1'b1),
        .CLKHFEN (1'b1),
        .CLKHF   (clk)
    );

    // --- core ---------------------------------------------------------------
    wire [7:0] din, dout;
    wire       dout_oe;
    wire       led_activity_int, led_bist_int;
    wire       diag_lamp;
    wire       st_zp_tog;
    wire       cpu_silent;
    wire       bus_mature;
    wire       st_por_done;
    wire       st_contention;
    wire [7:0] st_fight_bits;
    wire       st_astuck, st_dstuck;
    wire       st_wr_seen;
    // ⚠ WAS DEAD, NOW REPORTED -- and the measurement that made that possible is
    // the point. Wired to DIAG code 1 on 2026-09-01. An 8-SEED SWEEP SAID IT
    // COST 2.90 MHz AND THE 8-of-8 SEED MARGIN, AND THAT WAS NOISE: the 8-seed
    // mean has a standard error of 0.79 MHz, so the error on a DIFFERENCE
    // between two of them is 1.12, and costs of that size cannot be read off it.
    // Re-measured over 24 seeds: -0.60 MHz +/- 0.73, which is 0.8 sigma.
    // Indistinguishable from placement noise. Both configurations pass 23/24.
    // ⚠ 8 SEEDS IS NOT ENOUGH TO ATTRIBUTE A COST BELOW ~2 MHz on this design.
    wire       spi_unlocked;
    wire       c_sck, c_mosi, c_cs_n;   // core's SPI, before the MARKER override

    // ⚠ MARKER=6: STATIC DRIVE TEST -- DOES THE FABRIC OWN THE SPI PINS?
    // Everything that has ever reached this flash went through the configuration
    // engine or the programmer, never the user logic. The datasheet grants
    // "Released to user I/O after configuration" to SPI_SI, SPI_SO and SPI_SCK
    // -- and NOT, in the same table, to SPI_SS_B. If the config block retains
    // chip select, the fabric can clock and shift all it likes while the flash is
    // never selected: silent to RDSR, silent to WREN, MISO floating at $FF.
    // That is every symptom seen on 2026-09-05/06.
    //
    // Three DC levels asserted the moment configuration ends, so a meter settles
    // it with no timing, no scope and no C64:
    //     U9 pin 1 (CS)  -> expect LOW   0 V
    //     U9 pin 6 (CLK) -> expect HIGH  3.3 V
    //     U9 pin 5 (DI)  -> expect HIGH  3.3 V
    // CS high while the other two sit as commanded = the config block owns
    // SPI_SS_B, and the field updater cannot work on this silicon as wired.
    // ⚠ TEST FIRMWARE ONLY. It holds the flash SELECTED, so the board may not
    // reconfigure cleanly afterwards -- the programmer is the way out.
    assign spi_sck  = (MARKER == 3'd6) ? 1'b1 : c_sck;
    assign spi_mosi = (MARKER == 3'd6) ? 1'b1 : c_mosi;
    assign spi_cs_n = (MARKER == 3'd6) ? 1'b0 : c_cs_n;   // -> DIAG code 1, via s_unlock below
    wire       msg_go;

    c64ram u_core (
        .clk          (clk),
        .ras_n        (ras_n),
        .cas_n        (cas_n),
        .we_n         (we_n),
        .ma           (ma),
        .din          (din),
        .dout         (dout),
        .dout_oe      (dout_oe),
        .prog_req_n   (prog_req_n),
        .spi_miso     (spi_miso),
        .reset_hold_n (reset_hold_n),
        .led_activity (led_activity_int),
        .led_bist     (led_bist_int),
        .stat_por_done  (st_por_done),
        .stat_contention(st_contention),
        .stat_fight_bits(st_fight_bits),
        .stat_zp_tog    (st_zp_tog),
        .cpu_silent     (cpu_silent),
        .bus_mature     (bus_mature),
        .stat_addr_stuck(st_astuck),
        .stat_data_stuck(st_dstuck),
        .stat_wr_seen   (st_wr_seen),
        .spi_sck (c_sck), .spi_mosi(c_mosi),
        .spi_cs_n(c_cs_n), .spi_unlocked(spi_unlocked)
    );

    // --- bidirectional data pins -------------------------------------------
    // PIN_TYPE 6'b1010_01: unregistered tristate output, unregistered input.
    // Unregistered matters — a registered output would add a clock of latency
    // to the read path, which §5.5 has no room for.
    SB_IO #(
        .PIN_TYPE    (6'b1010_01),
        .PULLUP      (1'b0)
    ) u_data [7:0] (
        .PACKAGE_PIN   (d),
        .OUTPUT_ENABLE (dout_oe),
        .D_OUT_0       (dout),
        .D_IN_0        (din)
    );

    // --- host activity ------------------------------------------------------
    // ⚠ THIS IS A PROXY AND ITS LIMIT IS REAL. ERRATA D-8 records that LED2 is
    // saturated by design because a FLOATING cas_n on the bench looks exactly
    // like bus traffic -- measured 3.29 V at R13.1 with no C64 attached. The
    // same caveat applies here: this reports "RAS is toggling", which on a
    // fitted board means the machine is running, and on the bench means
    // nothing at all. It separates "my board is dead" from "my C64 is dead"
    // IN THE MACHINE, which is where a user reads it.
    //
    // ⚠ EDGE-COUNTED, NOT LEVEL-SAMPLED. A held-low RAS is not activity; only
    // a falling edge reloads the timer. That is the difference between "the
    // host is running" and "something is stuck".
    //
    // ~349 ms at 48 MHz: longer than any legitimate gap in C64 RAS traffic
    // (refresh alone gives 5 per raster line) and short enough that unplugging
    // the machine shows up within a second.
    // ⚠ DIAG RUNS ON ITS OWN 10 kHz OSCILLATOR, AND THAT IS THE ONLY REASON
    // IT FITS. Built on the 48 MHz clock the design managed 46-56 MHz across
    // every seed, placer setting and flow flag tried -- against a 57.6 MHz
    // gate -- because ANY logic added to that domain costs ~8 MHz (one dummy
    // flip-flop did, on a chip 6% full: REVC-SPEC.md section 13). The lamp
    // blinks at ~5 Hz and has no use whatsoever for a 48 MHz clock, so it does
    // not take one. SB_LFOSC is otherwise unused (ICESTORM_LFOSC 0/1) and
    // nextpnr constrains it at 10 kHz, which nothing here can miss.
    //
    // ⚠ EVERYTHING CROSSING IN IS SYNCHRONISED. The status bits and the RAS
    // toggle come from faster domains; each gets two flops in this one before
    // anything reads it. They are all slow-changing next to a 100 us tick, so
    // the only hazard is metastability, not missed events.
    generate if (DIAG_ENABLE) begin : g_diag
        wire clklf;
        SB_LFOSC u_lfosc (
            .CLKLFPU (1'b1),
            .CLKLFEN (1'b1),
            .CLKLF   (clklf)
        );

        // --- host activity ---------------------------------------------------
        // ⚠ CLOCKED BY THE HOST'S OWN RAS EDGE, not sampled. At 10 kHz a level
        // sample would miss RAS entirely -- it cycles thousands of times faster.
        // A toggle flipped by the falling edge survives to be seen at any speed.
        // The caveat from ERRATA D-8 still applies: a FLOATING ras_n on the
        // bench looks exactly like a running machine.
        reg ras_tog = 1'b0;
        always @(negedge ras_n) ras_tog <= ~ras_tog;

        reg [2:0] ras_sync = 3'd0;
        always @(posedge clklf) ras_sync <= {ras_sync[1:0], ras_tog};
        wire ras_seen = ras_sync[2] ^ ras_sync[1];

        // ~410 ms of silence before the board reports "no host". Same
        // single-bit expiry trick as everywhere else: count down into an extra
        // top bit so "expired" is a flop output and not a 13-input OR.
        reg [12:0] host_cnt = 13'h1000;            // bit 12 set = expired
        always @(posedge clklf) begin
            if (ras_seen)           host_cnt <= 13'h0FFF;
            else if (!host_cnt[12]) host_cnt <= host_cnt - 13'd1;
        end
        wire host_active = ~host_cnt[12];

        // --- is the CPU executing? -------------------------------------------
        // ⚠ THE SAME SHAPE AS host_active ABOVE, AND FOR THE SAME REASON. The
        // core toggles zp_tog on every zero-page or stack access; the TIMING
        // happens here, at 10 kHz, where it is free. Doing it in the CAS domain
        // instead cost 3.34 MHz over 24 seeds -- not depth, congestion.
        // ~410 ms without the 6502 touching page 0 or the stack means it is not
        // executing. A running 6502 cannot go that long: every JSR, RTS and
        // interrupt uses the stack.
        reg [2:0] zp_sync = 3'd0;
        always @(posedge clklf) zp_sync <= {zp_sync[1:0], st_zp_tog};
        wire zp_seen = zp_sync[2] ^ zp_sync[1];

        reg [12:0] zp_cnt = 13'h1000;
        always @(posedge clklf) begin
            if (zp_seen)          zp_cnt <= 13'h0FFF;
            else if (!zp_cnt[12]) zp_cnt <= zp_cnt - 13'd1;
        end
        assign cpu_silent = zp_cnt[12] & host_active;   // only meaningful if the bus runs

        // --- has the bus been exercised enough to believe a verdict? ---------
        // ⚠ WITHOUT THIS THE BOARD LIES ABOUT A MACHINE THAT CRASHES EARLY.
        // The stuck and shorted detectors are gated only RELATIVELY -- "some
        // line toggled and this one did not" -- which is satisfiable within a
        // handful of bus cycles. A machine that dies part-way through boot stops
        // with the accumulators half-filled, and the board then names an address
        // line that was simply never USED yet. That is a wrong repair sent to a
        // real person, which is worse than saying nothing.
        //
        // A healthy C64 exercises every address line and every pair thousands of
        // times over in its power-on RAM test alone. Two seconds of bus activity
        // is far beyond that and far below human patience.
        //
        // ⚠ COUNTED HERE, AT 10 kHz, NOT IN THE CAS DOMAIN. Sixteen counter
        // flops there cost 3.34 MHz over 24 seeds -- congestion, not depth. This
        // is the fourth feature to be moved for that reason.
        // ⚠ AND IT COUNTS ONLY WHILE THE BUS RUNS, so a machine sitting in reset
        // does not mature its way to a verdict it never earned.
        // Counting down into an extra top bit keeps "mature" a flop output
        // instead of a 15-input NOR -- the same trick as host_cnt above.
        reg [15:0] mat_cnt = 16'd20000;                 // ~2 s at 10 kHz
        always @(posedge clklf)
            if (host_active && !mat_cnt[15]) mat_cnt <= mat_cnt - 16'd1;
        assign bus_mature = mat_cnt[15];

        // --- stuck lines, synchronised in --------------------------------------
        // ⚠ TWO BITS. The evaluation happens in the CAS domain in c64ram.v --
        // shipping 48 raw accumulator bits here to be evaluated cost 2.5 MHz in
        // routing alone. Both are slow-changing levels; two flops each.
        reg [1:0] s_astuck = 2'b00, s_dstuck = 2'b00;
        always @(posedge clklf) begin
            s_astuck <= {s_astuck[0], st_astuck};
            s_dstuck <= {s_dstuck[0], st_dstuck};
        end

        // --- CPU-stopped detector (screen diagnostic) -------------------------
        // ⚠ WRITES, NOT ACTIVITY. host_cnt above times RAS, and RAS keeps
        // toggling after the CPU dies because the VIC is still fetching. The
        // VIC has no write cycle at all, so a write is the only proof the CPU
        // is executing -- and writes stopping while fetches continue is exactly
        // the fault this reports: the screen works, nothing else does.
        // ⚠ SAMPLE A LEVEL, DO NOT EDGE-DETECT A TOGGLE. The old form was
        // `wr_sync[2] ^ wr_sync[1]` over a toggle that flips on every write --
        // which at 1 MHz against this 10 kHz clock misses every even-numbered
        // burst and reported a live CPU as dead. The core now stretches the
        // indication past one tick, so two flops and the plain level are both
        // correct and cheaper.
        reg [1:0] wr_sync = 2'd0;
        always @(posedge clklf) wr_sync <= {wr_sync[0], st_wr_seen};
        wire wr_seen = wr_sync[1];

        // ⚠ ARM ONLY AFTER A WRITE HAS BEEN SEEN. "Never started" and "started
        // then died" are different faults, and only the second leaves the VIC
        // with sane $D018/$DD00 pointers to render with. Arming on the first
        // write means the message is never painted over a machine that is
        // merely still booting.
        reg armed_wr = 1'b0;
        // ~3.3 s of no writes. Same single-bit expiry trick as host_cnt: count
        // down into an extra top bit so "expired" is a flop output, not a wide
        // OR. 32767 ticks at 10 kHz.
        reg [15:0] wr_cnt = 16'h8000;              // bit 15 set = expired
        always @(posedge clklf) begin
            if (wr_seen) begin
                wr_cnt   <= 16'h7FFF;
                armed_wr <= 1'b1;
            end else if (!wr_cnt[15]) begin
                wr_cnt <= wr_cnt - 16'd1;
            end
        end
        // ⚠⚠ DISABLED. "NO RAM WRITES" CANNOT TELL A CRASHED CPU FROM A PAUSED
        // ONE, and the board scribbled its diagnostic over a perfectly healthy
        // machine. The Ultimate II freezer stops the 6510, so entering its menu
        // stops RAM writes, and ~3.3 s later this fired and painted screen_msg
        // over the cartridge's own menu -- a pattern of dots, because that menu
        // uses a different screen base and charset. Observed on Rev B board #1,
        // 2026-09-05; never on Rev A, whose bitstream predates screen_msg.
        // A freezer, a cartridge menu, a debugger or any program that idles
        // without writing all look identical to a dead CPU by this measure, and
        // ANY timeout is guessable-past. The detector was not malfunctioning --
        // its premise is false.
        // ⚠ Carl's call, 2026-09-05: "The screen diagnostics are causing more
        // trouble than they are worth. I would be happy with just using flash
        // codes on the DIAG LED." The codes are unaffected: they are driven by
        // diag_codes below, not by this.
        // Full removal of screen_msg is a separate change; this is the one line
        // that stops the board writing to RAM uninvited.
        assign msg_go = 1'b0;

        // --- status, synchronised in ------------------------------------------
        reg [1:0] s_por = 0, s_armed = 2'b00;
        reg [1:0] s_fight = 0;   // sticky at source, in the CAS domain
        reg [1:0] s_unlock = 0;
        always @(posedge clklf) begin
            s_por  <= {s_por[0],  st_por_done};
            s_fight <= {s_fight[0], st_contention};
            s_unlock <= {s_unlock[0], spi_unlocked};
            // ⚠ ARMED IS THE JUMPER ITSELF, not the unlock state: the
            // risk exists the moment J13 is in, long before any key.
            s_armed  <= {s_armed[0], ~prog_req_n};
        end

        wire diag_int;
        diag_codes u_diag (
            .clk         (clklf),
            .por_done    (s_por[1]),
            .contention  (s_fight[1]),
            .flash_unlocked (s_unlock[1]),
            .flash_armed    (s_armed[1]),
            .addr_stuck  (s_astuck[1]),
            .data_stuck  (s_dstuck[1]),
            .host_active (host_active),
            .diag        (diag_int)
        );

        reg led_diag_r = LED_ACTIVE_LOW;
        always @(posedge clklf)
            led_diag_r <= LED_ACTIVE_LOW ? ~diag_int : diag_int;
        assign diag_lamp    = led_diag_r;
    end else begin : g_nodiag
        assign diag_lamp = LED_ACTIVE_LOW;
        assign cpu_silent = 1'b0;   // no slow clock, so no timer
        assign bus_mature = 1'b0;   // and nothing may be believed without one
        // ⚠ THE SCREEN DIAGNOSTIC IS TIMED ON SB_LFOSC, so with DIAG_ENABLE=0
        // there is no oscillator to time it with. Tie the trigger off rather
        // than leaving it floating: an undriven `go` would paint the message at
        // random. DIAG_ENABLE=0 is a build without the 10 kHz domain at all.
        assign msg_go = 1'b0;
    end endgenerate

    // ⚠ REGISTERED, not a bare inverter. Inverting combinationally on the way
    // to the pad cost ~7 MHz of routed Fmax -- 50.7..54.6 MHz across six
    // placement seeds, against the 57.6 MHz the industrial oscillator can
    // reach (D-5). Registering breaks the path to the pad and costs one clock
    // of latency on an LED, which is worth nothing.
    // ⚠ SENSE IS A PARAMETER — ERRATA D-11, so all four device wrappers state it
    // the same way instead of three of them assuming the opposite. Default is
    // Rev B (active low). Set 0 for a Rev A board, including reworked #2.
    //
    // The register initialises to the DARK level either way, so the LEDs are off
    // from the first clock rather than flashing during start-up.
    reg led_activity_r = LED_ACTIVE_LOW, led_bist_r = LED_ACTIVE_LOW;
    always @(posedge clk) begin
        led_activity_r <= LED_ACTIVE_LOW ? ~led_activity_int : led_activity_int;
        led_bist_r     <= LED_ACTIVE_LOW ? ~led_bist_int     : led_bist_int;
    end
    assign led_activity_n = led_activity_r;      // ERRATA F-7
    // 3 = D3 mirrors SPI_SCK -- flickering means the port IS clocking the flash,
    //     so any failure is at the flash end, not the decode.
    assign led_bist_n     = (MARKER == 3'd3) ? (LED_ACTIVE_LOW ? ~spi_sck
                                                                :  spi_sck) :
                            (MARKER == 3'd2) ? (LED_ACTIVE_LOW ? prog_req_n
                                                                : ~prog_req_n) :
                            (MARKER == 3'd1) ? led_activity_r :
                            diag_lamp;   // LED3 is the code lamp, always
    // led_diag_n is driven inside the DIAG generate below -- in the 10 kHz
    // domain, so that not even its output register lands on the 48 MHz clock.

endmodule

`default_nettype wire
