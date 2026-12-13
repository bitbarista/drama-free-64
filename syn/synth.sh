#!/bin/bash
# Synthesis, place-and-route and bitstream for c64ram_top.
# Requires oss-cad-suite on PATH:  export PATH=~/oss-cad-suite/bin:$PATH
set -e
cd "$(dirname "$0")/.."
mkdir -p syn/build
# ⚠ EVERY RTL FILE MUST BE LISTED HERE. yosys does not search for modules: a
# file left out becomes "Module `\\diag_codes' ... is not part of the design"
# and the build stops. It stops loudly, but a SWEEP that greps the log for an
# Fmax reads eight failed builds as eight missing numbers, so add the file
# here in the same commit as the file itself.
# DIAG flash codes are OFF by default and the design does not close with them
# on -- 45.46..48.43 MHz over eight seeds against REQ_MHZ below. Build and
# re-measure with:   DIAG_ENABLE=1 PNR_SEED=n ./syn/synth.sh
# REVC-SPEC.md section 13 has the full measurement and why it is not diag_codes'
# fault. The gate below still applies, so this cannot ship a slow bitstream.
DIAG=${DIAG_ENABLE:-1}
# ⚠ ONE IMAGE FOR EVERY REVISION SINCE 2026-09-06. LED3 always carries the DIAG
# codes, D7 is being deleted from Rev C, and there is no longer a Rev B image and
# a Rev C image to keep straight. The old split existed because sharing LED3 with
# a flash code had been measured at 48.8-56.1 MHz against a 57.6 gate -- with
# BIST and screen_msg in the design. Without them it routes at 76.80.
# ⚠ MARKER=1 builds TEST firmware whose D3 mirrors bus activity, so a field
# update can be seen to have taken. Never ship it.
MARK=${MARKER:-0}   # 1 = activity mirror, 2 = show J13
yosys -p "read_verilog rtl/c64ram.v rtl/diag_codes.v rtl/spi_port.v rtl/c64ram_top.v; \
          chparam -set DIAG_ENABLE $DIAG -set MARKER $MARK c64ram_top; \
          synth_ice40 -top c64ram_top -json syn/build/c64ram.json"
# --up5k, because the UP5K is what is FITTED. There is no ICE40UP3K in SG48 in
# JLCPCB's library (only UWG30 WLCSP, zero stock), so the assembly BOM orders
# ICE40UP5K-SG48I / C2678152 -- see EDD 5.1.2 and 8, which require the board to
# accept either. The two are pin-identical with the same four SPRAM blocks, but
# the DEVICE IDs differ: a UP3K bitstream will not configure a UP5K. Swap back
# to --up3k only if a UP3K is actually being soldered.
# ⚠ THE CONSTRAINT nextpnr APPLIES IS NOT THE ONE THAT MATTERS.
#
# nextpnr derives its own constraint from the SB_HFOSC primitive -- the log says
# "Derived frequency constraint of 48.0 MHz for net clk" -- and IGNORES --freq
# for that net. So its PASS/FAIL is against 48.0 MHz, the oscillator's NOMINAL.
#
# SB_HFOSC is not trimmed. FPGA-DS-02008 Table 4.11: +/-10% over commercial
# junction temperature, +/-20% over industrial -- and the fitted part is
# ICE40UP5K-SG48*I*. The design must therefore close at 57.6 MHz, not 48. A
# "PASS at 48.00 MHz" means nothing on its own, which is why the shortfall
# survived: the flow was validating a number the hardware does not guarantee.
#
# So: run place-and-route, then check the REPORTED Fmax against the real
# requirement ourselves.
# ⚠ PNR_SEED IS 6 ON THIS BRANCH, AND IT WAS 4, WHICH DID NOT CLOSE. The F-9
# structural work re-rolled every seed: seed 4 went from closing to 54.88 while
# seed 6 rose to 62.45. Nothing about the flash port changed between those two
# measurements -- that is ERRATA F-9's routing lottery, not a property of any
# feature.
# THE SEED MUST BE RE-SWEPT AND RE-PINNED AFTER ANY RTL CHANGE; a seed that
# closed before proves nothing after, and a stale pin is a build that fails the
# gate for a reason that has nothing to do with the change under test.
# ⚠ SWEEP 24 SEEDS, NOT 8, BEFORE ATTRIBUTING A COST TO A CHANGE. The 8-seed
# mean has a standard error of 0.79 MHz on this design, so the error on a
# DIFFERENCE between two 8-seed means is 1.12 -- and a whole session's worth of
# "this feature costs 0.2 / 0.5 / 1.5 MHz" was read off exactly that. It was
# noise. The flash-unlock indicator "cost 2.90 MHz and the 8-of-8 margin" on 8
# seeds; on 24 it is -0.60 +/- 0.73, which is 0.8 sigma and indistinguishable
# from nothing. Only a difference of roughly 2 MHz or more is real here.
# 24-seed sweep for this branch: mean 60.24, sd 2.47, 23 of 24 closing; only
# seed 2 misses. Seed 15 measured 63.71 MHz here, and seed 13 the same.
# ⚠ PICK ON MARGIN, NOT ON RANK. Seed 6 was the previous pin and still closes,
# at 57.64 against a 57.6 gate -- 0.04 MHz, which is not a margin, it is a
# coincidence. A pin that close will fail on the next unrelated edit and send
# someone hunting a regression that is not there.
REQ_MHZ=57.6                       # 48 MHz + 20%, industrial grade
# ⚠ --sdc IS WHAT PUTS THE REAL NUMBER IN FRONT OF THE TOOL, NOT --freq.
# nextpnr derives 48.0 MHz for `clk` from SB_HFOSC and --freq cannot displace a
# derived constraint -- 60/75/100 give byte-identical results. syn/c64ram.sdc
# overrides it to 57.6 and nextpnr then EXITS 1 when the design misses. It does
# not make the design faster (measured identical to 2 d.p. with and without);
# it makes the failure structural instead of a grep. --freq 48 stays for the
# other domains, which have no constraint of their own and need some target.
# ⚠ PIPESTATUS, NOT $?. `| tee` returns tee's status, so without this the
# tool's own verdict is thrown away and the gate below is the only check left.
set +e
nextpnr-ice40 --up5k --package sg48 --pcf syn/c64ram.pcf \
    --json syn/build/c64ram.json --asc syn/build/c64ram.asc --freq 48 \
    --sdc syn/c64ram.sdc \
    --seed "${PNR_SEED:-15}" 2>&1 | tee syn/build/pnr.log
PNR_RC=${PIPESTATUS[0]}
set -e
# ⚠ THE CLOCK NAME IS PADDED WHEN THERE IS MORE THAN ONE DOMAIN. nextpnr
# right-aligns the names, so "for clock 'clk'" stops matching the moment a
# second clock exists and FMAX comes back EMPTY -- which the awk below then
# reads as "TIMING FAIL:  MHz", a pass/fail decision made on nothing. It fails
# closed, but it fails blind, and it hid a real 53.94 MHz result the first time
# a second oscillator was added. Match the padding, and refuse to proceed at
# all if the number is missing.
FMAX=$(grep -E "Max frequency for clock +'clk':" syn/build/pnr.log | tail -1 \
       | grep -oE '[0-9]+\.[0-9]+ MHz' | head -1 | cut -d' ' -f1)
if [ -z "$FMAX" ]; then
    echo "CANNOT READ Fmax for clock 'clk' from syn/build/pnr.log -- refusing to"
    echo "guess. The report format or the clock name has changed; fix this"
    echo "extraction rather than the gate."
    exit 1
fi
echo "routed Fmax: ${FMAX} MHz   (required >= ${REQ_MHZ} MHz)"
# ⚠ TWO INDEPENDENT CHECKS ON PURPOSE. The awk below reads the reported number;
# PNR_RC is nextpnr's own verdict against syn/c64ram.sdc. Either alone has a
# blind spot: the grep cannot see a report-format change (it already came back
# EMPTY once when a second clock domain appeared and padded the name), and the
# exit code cannot tell a timing failure from any other failure. Disagreement
# between them means the flow is broken, not the design -- say so and stop.
awk -v f="$FMAX" -v r="$REQ_MHZ" 'BEGIN{ if (f+0 < r+0) {
  printf "TIMING FAIL: %s MHz < %s MHz -- the oscillator can outrun the design.\n", f, r
  exit 1 } }'
GATE_RC=$?
if [ "$GATE_RC" -ne "${PNR_RC:-0}" ]; then
    echo "FLOW BROKEN: nextpnr exited ${PNR_RC}, but the Fmax gate says ${GATE_RC}"
    echo "(${FMAX} MHz vs ${REQ_MHZ} MHz). These two must agree. Fix the flow --"
    echo "do NOT pick whichever answer is more convenient."
    exit 1
fi
[ "$GATE_RC" -eq 0 ] || exit 1
icepack syn/build/c64ram.asc syn/build/c64ram.bin
echo "bitstream: syn/build/c64ram.bin"
