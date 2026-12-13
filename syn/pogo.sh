#!/bin/bash
# Hands-free flashing with a hand-held pogo-pin probe on J12.
#
#   syn/pogo.sh                          # syn/build/c64ram.bin, the shipped image
#   syn/pogo.sh syn/build/diag.bin       # any other image
#   syn/pogo.sh --usb-last updater/out/flash-initial.bin
#                                        # a new board: seat the probe, THEN plug the USB in
#   syn/pogo.sh --sound-test             # check the voice prompts, then exit
#
# Both hands are on the probe, so nothing here waits for the keyboard. The
# script polls the flash ID over J12; when it reads the Winbond ID twice in a
# row the pins are seated, and it writes and verifies through syn/flash.sh.
# Every state change is SPOKEN, because your eyes are on the pins:
#
#   "ready"     armed, press the probe on
#   "contact"   ID read twice, writing now -- keep holding
#   "pass"      VERIFY OK -- lift off, next board
#   "fail"      anything else -- lift off and press on again to retry
#
# After either result it waits for the probe to come OFF before it re-arms, so
# a board is never written twice by a probe that was just left resting on it.
#
# THE PROBE (checked 2026-10-01 against the Rev D J12 pad nets). The 10-way
# connector sits on the breakout's bottom row starting at 5V, so 3V is left
# bare and connector pin n is: 5V GND D0 D1 D2 D3 D4 D5 D6 D7.
#
#   J12  net        pogo    10-way  FT232H
#    1   VPROG      black     1     5V      <- BLACK IS +5V, BROWN IS GND
#    2   GND        brown     2     GND
#    3   SPI_CS_N   red       7     D4
#    4   SPI_SCK    orange    3     D0
#    5   SPI_MOSI   yellow    4     D1
#    6   SPI_MISO   green     5     D2
#    7   CRESET_N   blue     10     D7
#
# ⚠ D6 IS EMPTY, so iceprog's "cdone: high" line is the FT232H's own floating
# input, NOT the board's CDONE. It proves nothing; TP2 is the only CDONE reading.
#
# Shift the connector one pin left onto 3V and brown shorts USB 5V to ground.
# Meter it first: black-to-brown reads +5 V at the tips.
#
# SPACE forces a write immediately (if the ID check is the thing that is
# wrong); q quits. Neither is needed in normal use.
#
# The write itself is syn/flash.sh, unchanged -- iceprog, never openFPGALoader
# (ERRATA D-13), and both the exit status and "VERIFY OK" must agree. A probe
# that slips mid-write fails the verify; it cannot pass a partial image.
set -u
cd "$(dirname "$0")/.."
export PATH=~/oss-cad-suite/bin:$PATH

# The ID the bodged Rev C board returned (ERRATA F-14): Winbond, W25Q16, 2 MB.
# A board with no power reads 00 00 00 00 or FF FF FF FF, so this also proves
# the probe's power and ground pins are seated, not just the SPI ones.
WANT_ID="0xEF 0x40 0x15"

say() {
    echo ">> $*"
    if command -v spd-say >/dev/null 2>&1; then
        spd-say -w -r 20 "$*" 2>/dev/null || printf '\a'
    else
        printf '\a'
    fi
}

if [ "${1:-}" = "--sound-test" ]; then
    for w in ready contact pass fail; do say "$w"; done
    exit 0
fi

USB_LAST=0
if [ "${1:-}" = "--usb-last" ]; then USB_LAST=1; shift; fi
BIN="${1:-syn/build/c64ram.bin}"
[ -f "$BIN" ] || { echo "no such file: $BIN"; exit 1; }
command -v iceprog >/dev/null 2>&1 || { echo "iceprog not found in ~/oss-cad-suite/bin"; exit 1; }

ft232h() { lsusb | grep -q "0403:6014"; }
read_id() {   # prints "0xEF 0x40 0x15 0x00" or nothing
    iceprog -t 2>&1 | sed -n 's/^flash ID: *//p' | head -1
}

# --usb-last: probe seated on J12 with NO power, THEN the FT232H's USB plugged in
# (as MOSaic's pogo.sh). VPROG powers the board, so this is bench only.
if [ "$USB_LAST" = "1" ]; then
    echo "image: $BIN  $(stat -c%s "$BIN") bytes  md5 $(md5sum "$BIN" | cut -d' ' -f1)"
    if ft232h; then
        say "unplug the programmer"
        echo "   the FT232H is on USB: UNPLUG it (the probe must be seated with no power)"
        while ft232h; do sleep 0.5; done
    fi
    say "seat the probe, then plug in the programmer"
    echo "   probe on J12 first (black = 5V on pin 1, brown = GND), held still; THEN plug the FT232H's USB in"
    while ! ft232h; do sleep 0.3; done
    sleep 1.5
    id=$(read_id)
    case "$id" in
        "$WANT_ID"*) ;;
        *) echo "== flash ID '$id', want '$WANT_ID': not seated, or no power -- NOTHING WRITTEN"
           say "fail"; say "unplug the programmer, then lift the probe"; exit 1 ;;
    esac
    say "contact"
    syn/flash.sh "$BIN"; RC=$?
    [ "$RC" -eq 0 ] && say "pass" || say "fail"
    say "unplug the programmer, then lift the probe"
    echo "   UNPLUG THE USB FIRST, then lift the probe"
    exit "$RC"
fi

# Preflight: everything that can be checked BEFORE you pick up the probe.
ft232h || { echo "FT232H (0403:6014) not on USB -- plug it in"; exit 1; }
echo "image: $BIN  $(stat -c%s "$BIN") bytes  md5 $(md5sum "$BIN" | cut -d' ' -f1)"
seated() { case "$(read_id)" in "$WANT_ID"*) return 0 ;; *) return 1 ;; esac; }

# Raw keypresses, restored on any exit.
STTY=$(stty -g); trap 'stty "$STTY"; echo; echo "passed: $PASS  failed: $FAIL"' EXIT
stty -icanon -echo min 0 time 0

key() { local k; k=$(dd bs=1 count=1 2>/dev/null); printf '%s' "$k"; }

PASS=0; FAIL=0
while :; do
    say "ready"
    # Wait for two consecutive good IDs (debounce), or SPACE.
    hits=0
    while [ $hits -lt 2 ]; do
        case "$(key)" in
            q) exit 0 ;;
            " ") hits=2; break ;;
        esac
        if seated; then hits=$((hits+1)); else hits=0; fi
        sleep 0.2
    done

    say "contact"
    T0=$(date +%s.%N)
    syn/flash.sh "$BIN"; RC=$?
    DT=$(printf '%.1f' "$(echo "$(date +%s.%N) - $T0" | bc)")

    if [ "$RC" -eq 0 ]; then
        PASS=$((PASS+1)); echo "== PASS in ${DT}s ($PASS passed, $FAIL failed)"; say "pass"
    else
        FAIL=$((FAIL+1)); echo "== FAIL after ${DT}s ($PASS passed, $FAIL failed)"; say "fail"
    fi

    # Re-arm only once the probe is off: three consecutive non-ID reads.
    misses=0
    while [ $misses -lt 3 ]; do
        [ "$(key)" = q ] && exit 0
        if seated; then misses=0; else misses=$((misses+1)); fi
        sleep 0.2
    done
done
