#!/usr/bin/env python3
"""
The updater shares two constants with other languages. Prove they still agree.

  1. the unlock key   -- an LFSR in Verilog, a byte table in 6502
  2. the CRC16 polynomial -- Python in mkfirmware.py, 6502 in flash.asm

⚠ NOTHING ELSE WOULD CATCH A DRIFT. The key lives as an LFSR seed and taps in
rtl/spi_port.v, and as sixteen literal bytes in updater/flash.asm. Change either
and every test still passes, every gate stays green, the board still builds --
and the updater silently stops being able to unlock a board in someone's house,
which is the one situation this whole feature exists to prevent.

Both sides are re-derived from the RTL here; the .asm is only ever checked
against it, never trusted as the source.

    python3 updater/check_key.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RTL = ROOT / "rtl" / "spi_port.v"
ASM = ROOT / "updater" / "flash.asm"


def rtl_key(param="KEY_SEED"):
    """Re-derive a sequence from the RTL's own seed, taps and length."""
    src = RTL.read_text()
    m = re.search(r"parameter\s+\[7:0\]\s+" + param + r"\s*=\s*8'h([0-9A-Fa-f]{2})", src)
    if not m:
        sys.exit(f"{param} not found in rtl/spi_port.v")
    seed = int(m.group(1), 16)

    m = re.search(r"parameter\s+integer\s+KEY_LEN\s*=\s*(\d+)", src)
    if not m:
        sys.exit("KEY_LEN not found in rtl/spi_port.v")
    length = int(m.group(1))

    # ⚠ THE TAPS ARE READ FROM THE RTL, NOT ASSUMED. Hard-coding them here would
    # mean a third copy of the same constant, which is the problem this file
    # exists to solve rather than a solution to it.
    m = re.search(r"lfsr_next\s*=\s*\{v\[6:0\],\s*([^}]+)\}", src)
    if not m:
        sys.exit("lfsr_next feedback expression not found in rtl/spi_port.v")
    taps = [int(t) for t in re.findall(r"v\[(\d+)\]", m.group(1))]

    out, v = [], seed
    for _ in range(length):
        out.append(v)
        fb = 0
        for t in taps:
            fb ^= (v >> t) & 1
        v = ((v << 1) | fb) & 0xFF
    return out, seed, length, taps


def asm_key():
    src = ASM.read_text()
    m = re.search(r"^key\s+!byte\s+([^\n]+)", src, re.M)
    if not m:
        sys.exit("key table not found in updater/flash.asm")
    return [int(b.strip().lstrip("$"), 16) for b in m.group(1).split(",")]


def _residual(feed, key):
    """Run `feed` through the RTL's own matcher and return where it ends up.

    ⚠ THIS IS THE MATCHER'S REAL BEHAVIOUR: any wrong byte restarts, EXCEPT a
    byte that is the first key byte, which restarts at 1. Comparing prefixes --
    which this file did until 2026-09-01 -- tests a property nobody cares about.
    """
    idx = 0
    for b in feed:
        idx = idx + 1 if b == key[idx] else (1 if b == key[0] else 0)
    return idx


def check_keys_differ():
    """⚠ TYPING ONE KEY MUST LEAVE THE OTHER MATCHER AT ZERO.

    One key asks the board to paint a diagnostic. The other ARMS A FLASH ERASE.
    They arrive at the same address, so someone reaching for the report must not
    advance the flash matcher.

    ⚠ THE FIRST VERSION OF THIS CHECK COMPARED PREFIXES AND PASSED A KEY THAT WAS
    NOT SAFE. A maximal-length LFSR has ONE cyclic sequence, so two seeds are two
    PHASES of it: the old report seed $5A sat 13 steps behind $A5, so the report
    key ENDED with the unlock key's first three bytes and left the flash matcher
    3 of 16 advanced. The prefixes differed at byte 0, so the check said fine.
    Test the consequence, not the appearance.
    """
    rpt, rseed, rlen, taps = rtl_key("RPT_SEED")
    unl, useed, ulen, _ = rtl_key("KEY_SEED")
    print(f"   report key: seed ${rseed:02X}, {rlen} bytes")

    a, b = _residual(rpt, unl), _residual(unl, rpt)
    if a or b:
        print(f"   *** TYPING ONE KEY ADVANCES THE OTHER MATCHER ***")
        print(f"       report key leaves the UNLOCK matcher at {a}/{ulen}")
        print(f"       unlock key leaves the REPORT matcher at {b}/{rlen}")
        print( "       A user reaching for a diagnostic must not get closer to")
        print( "       arming a flash erase. Move the seeds further apart on the")
        print( "       LFSR cycle -- the antipode is the safest choice.")
        return False

    # ⚠ AND THE STRUCTURAL MARGIN, not just today's answer. Two seeds closer than
    # KEY_LEN on the cycle MUST overlap; this reports the distance so a future
    # longer key cannot silently reintroduce the fault.
    cyc, v = [], 0x01
    for _ in range(255):
        cyc.append(v)
        fb = 0
        for t in taps:
            fb ^= (v >> t) & 1
        v = ((v << 1) | fb) & 0xFF
    d = (cyc.index(rseed) - cyc.index(useed)) % 255
    margin = min(d, 255 - d)
    print(f"   seeds are {margin} steps apart on the LFSR cycle "
          f"(keys are {max(rlen, ulen)} bytes)")
    if margin <= max(rlen, ulen):
        print( "   *** THE SEEDS ARE CLOSER THAN THE KEY IS LONG ***")
        print( "       They cannot help overlapping. Today's residual may be 0")
        print( "       by luck; a longer key would break it.")
        return False
    print("   REPORT/UNLOCK KEYS: neither advances the other's matcher")
    return True


def main():
    want, seed, length, taps = rtl_key()
    got = asm_key()
    print(f"   RTL: seed ${seed:02X}, {length} bytes, taps v{taps}")
    print(f"   key: {' '.join(f'${b:02X}' for b in want)}")
    ok_keys = check_keys_differ()
    if got != want:
        print("   *** THE UPDATER'S KEY DOES NOT MATCH THE RTL ***")
        print(f"       flash.asm: {' '.join(f'${b:02X}' for b in got)}")
        print("       A board in the field would refuse to unlock. Regenerate the")
        print("       !byte table in updater/flash.asm from the sequence above.")
        return 1
    if len(got) != length:
        print(f"   *** length differs: RTL wants {length}, asm has {len(got)}")
        return 1
    # ⚠ AND CHECK THE ASSEMBLED BINARY, NOT ONLY THE SOURCE. The .prg is what
    # ships; a stale build with the old key would pass every source check.
    prg = ROOT / "updater" / "flash.prg"
    if prg.exists():
        blob = prg.read_bytes()
        if bytes(want) not in blob:
            print("   *** THE ASSEMBLED flash.prg DOES NOT CONTAIN THIS KEY ***")
            print("       The source agrees with the RTL but the binary is stale.")
            print("       Rebuild: acme -f cbm -o updater/flash.prg updater/flash.asm")
            return 1
        print(f"   flash.prg: {len(blob)} bytes, carries the matching key")
    else:
        print("   (flash.prg not built -- source checked only)")

    if not crc_agrees():
        return 1

    print("   UPDATER KEY: matches the RTL")
    return 0 if ok_keys else 1


def crc_agrees():
    """The CRC polynomial, in both languages.

    ⚠ THE FULL EQUIVALENCE WAS PROVEN BY RUNNING IT, not by reading it: the
    actual crc_byte routine from flash.asm was lifted into a probe, executed on a
    6502 under VICE over the bytes $00..$FF, and produced $3FBD -- the same value
    mkfirmware.py's Python computes. That needs an emulator, so it is not run
    here; what IS checked here, on every build, is that neither side's polynomial
    has since been edited out from under that result.
    """
    asm = ASM.read_text()
    host = (ROOT / "updater" / "mkfirmware.py").read_text()
    # 6502 folds $1021 as two halves: eor #$21 on the low byte, eor #$10 on high
    lo = "eor #$21" in asm
    hi = "eor #$10" in asm
    ref = "0x1021" in host
    if not (lo and hi and ref):
        print("   *** CRC POLYNOMIAL MISMATCH ***")
        print(f"       flash.asm has eor #$21={lo}, eor #$10={hi}; "
              f"mkfirmware.py has 0x1021={ref}")
        print("       A firmware file would fail its checksum on every board.")
        return False
    print("   CRC16: both sides use $1021 (equivalence measured at $3FBD)")
    return True


if __name__ == "__main__":
    sys.exit(main())
