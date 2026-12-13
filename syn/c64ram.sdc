# ---------------------------------------------------------------------------
# Timing constraints for c64ram_top.  ERRATA F-9.
#
# ⚠ THIS FILE EXISTS BECAUSE nextpnr WAS BEING ASKED THE WRONG QUESTION.
#
# The system clock is SB_HFOSC, and nextpnr reads that primitive's CLKHF_DIV
# and derives its own constraint from it:
#
#     Info: Derived frequency constraint of 48.0 MHz for net clk
#
# 48.0 MHz is the oscillator's NOMINAL. SB_HFOSC is not trimmed --
# FPGA-DS-02008 Table 4.11 gives +/-10% over commercial junction temperature
# and +/-20% over industrial, and the fitted part is ICE40UP5K-SG48*I*. The
# design must therefore close at 57.6 MHz. Every build before 2026-08-30 was
# validated against a number the hardware does not guarantee, and reported
# "PASS at 48.00 MHz" while sitting below the real requirement.
#
# ⚠ --freq DOES NOT FIX THIS AND SILENTLY APPEARS TO. --freq sets the target
# for nets with no constraint of their own; the HFOSC derivation has already
# claimed `clk`, so --freq 60/75/100 give byte-identical results. `--sdc` is
# the only input that overrides a derived constraint, and it says so:
#
#     Warning: Overriding derived constraint of 48.0 MHz on net clk
#              with user-specified constraint of 57.6 MHz.
#
# ⚠ WHAT THIS BUYS, AND WHAT IT DOES NOT. It does NOT make the design faster.
# Measured 2026-08-30 over three seeds with and without this file: Fmax is
# IDENTICAL to two decimal places (55.04, 53.63, 59.37). nextpnr's HeAP placer
# drives itself from NORMALISED criticality, so scaling the constraint leaves
# its decisions unchanged -- which is also why --placer-heap-timingweight looked
# inert when it was tried against the 48 MHz constraint.
#
# What it buys is that the TOOL now fails the build: nextpnr exits 1 when this
# target is missed. The gate stops being a grep bolted on afterwards and
# becomes structural. syn/synth.sh still checks the number independently --
# two mechanisms, because the grep is what catches a report-format change and
# the exit code is what catches the grep.
#
# ⚠ DO NOT READ THE SEED LOTTERY AS A CONSTRAINT PROBLEM. It is not. The
# critical path is 5.25 ns logic and 11.60 ns ROUTING -- 69% wire, hopping
# (12,2) -> (8,1) -> (15,1) -> (13,4) across the die. See ERRATA F-9.
# ---------------------------------------------------------------------------
create_clock -name clk -period 17.361 [get_nets clk]

# ⚠ BIST RUNS AT clk/2 AND MUST BE CONSTRAINED AT clk/2, or --freq applies the
# system target to it and the relaxation buys nothing. ERRATA F-9's root cause:
# the self-test has NO timing requirement -- it runs once, at power-on, inside
# the C64's 516 ms reset, and nothing waits on it -- yet it set the whole
# design's Fmax for a week. set_multicycle_path would have been the right tool
# and nextpnr rejects it ("Unsupported SDC command"), so the budget is bought
# structurally with a divided clock instead.
create_clock -name clk_bist -period 34.722 [get_nets u_core.clk_bist]

# ⚠ RAS AND CAS ARE ~1-2 MHz CLOCKS THAT WERE BEING HELD TO 48 MHz, and the
# design only ever passed because those domains were empty. `--freq 48` sets a
# target for every net WITHOUT a constraint of its own, and the host's strobes
# have none -- so nextpnr was asking a 1 MHz clock to close at 48, and the CAS
# domain reported 251 MHz against it and nobody looked.
#
# ⚠ THE MOMENT THAT DOMAIN WAS USED PROPERLY IT FAILED: the shorted-line matrix
# and the address accumulators brought it to 39.54 MHz, nextpnr exited 1, and
# synth.sh's two-check gate caught the disagreement -- the `clk` grep said PASS
# while the tool said FAIL. Neither was wrong; they were answering about
# different clocks.
#
# The C64 gives the VIC and the CPU one memory access each per ~1 us cycle, so
# CAS falls at most ~2 MHz. 125 ns is a 4x margin on the worst case and still
# leaves the CAS domain five times the budget it actually achieves.
create_clock -name cas_n -period 125.0 [get_nets cas_n]
create_clock -name ras_n -period 125.0 [get_nets ras_n]
