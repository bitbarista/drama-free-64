# Programming

A new board's configuration flash is empty. It is programmed once over J12 with an FT232H
USB adapter, and after that it can be updated from the C64 itself.

## The image

| File | Use |
|---|---|
| [`updater/out/flash-initial.bin`](../updater/out/flash-initial.bin) | **a new board**: the whole flash, the boot header and two copies of the bitstream |
| [`syn/build/c64ram.bin`](../syn/build/c64ram.bin) | the bare bitstream, as built by `syn/synth.sh` |
| [`updater/out/DRAMA.D64`](../updater/out/DRAMA.D64) | the updater disk, for updating from the C64 |

Use `flash-initial.bin` for a new board. The updater relies on the layout it sets up (a boot
header in its own 4 KB sector, and the two copies at `0x020000` and `0x040000`).

## J12

J12 is a 7-pin, 2.54 mm header. You can fit a header, or press a pogo-pin probe onto the bare
pads; [`syn/pogo.sh`](../syn/pogo.sh) is written for a hand-held probe.

| J12 | Signal | FT232H (iceprog) |
|---|---|---|
| 1 | VPROG (+5 V in) | 5V |
| 2 | GND | GND |
| 3 | SPI_CS_N | D4 |
| 4 | SPI_SCK | D0 |
| 5 | SPI_MOSI | D1 |
| 6 | SPI_MISO | D2 |
| 7 | CRESET_N | D7 |

Pin 1 powers the board from the adapter's 5 V on the bench, through the board's own
regulators, so a board out of the C64 needs nothing else.

## Programming a new board

You need the [IceStorm](https://github.com/YosysHQ/icestorm) tools (`iceprog`), for example
from the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build).

Program a new board on the bench, out of the C64, with the probe seated **before** the
programmer's USB is plugged in. [`syn/pogo.sh`](../syn/pogo.sh) talks you through it
hands-free:

1. With the programmer's USB **unplugged**, start the script:

   ```
   syn/pogo.sh --usb-last updater/out/flash-initial.bin
   ```

   If the FT232H is already plugged in, it asks you to unplug it and waits until you do.
   From here on the script speaks each step, so your eyes and both hands can stay on the
   probe.
2. When it says **"seat the probe, then plug in the programmer"**, press the probe onto J12
   and hold it still.
3. Plug the programmer's USB in. The script sees it arrive and reads the flash ID
   (`EF 40 15`, a Winbond W25Q16JV). It says **"contact"**, then writes and verifies the
   image.
4. It says **"pass"** only when the verify succeeds. Anything else is **"fail"**, and
   nothing is written if the ID read fails.
5. When it says **"unplug the programmer, then lift the probe"**, do exactly that, in that
   order.

If it failed, run the script again from step 1. The spoken prompts use `spd-say`
(speech-dispatcher) if it is installed; otherwise the terminal beeps and the prompts are
printed.

With a header fitted to J12 instead of a probe, the same order applies: connect the
programmer to J12 first, then plug its USB in. The script underneath is `flash.sh`, which can
also be run on its own:

```
syn/flash.sh updater/out/flash-initial.bin
```

`flash.sh` writes and verifies the image with `iceprog`, and fails unless `iceprog` both
exits cleanly and reports `VERIFY OK`. Use `iceprog`: some versions of openFPGALoader silently
fail to write above `0x10000` with this setup, which leaves a board that looks dead.

J13 does not need to be fitted to program over J12. `iceprog` holds the FPGA in reset and
talks to the flash directly.

### In the C64

The board can be programmed while it is in the C64 with the C64 on. Connect **no** power wire
(leave J12 pin 1 open), connect GND first, then the signals. The C64 crashes when CRESET goes
low; that is expected. Power-cycle the C64 afterwards.

## Updating from the C64

1. C64 off. Fit the J13 jumper. **Disconnect any programmer from J12**: it shares the flash's
   SPI lines and an attached FT232H stops the updater's writes.
2. Switch on. D3 blinks twice, repeatedly: the flash is writeable.
3. Put `DRAMA.D64` on a disk or an SD/USB drive adapter and run:

   ```
   LOAD"FLASH",8,1
   RUN
   ```

4. Wait for `UPDATE COMPLETE`. Don't switch off while the screen says
   `COMMITTING - DO NOT SWITCH OFF`.
5. C64 off. **Remove J13.** While it is fitted, any program can erase the flash.

If the flash doesn't answer, the updater says `FLASH IS NOT RESPONDING` and changes nothing:
check J13 is fitted and nothing is connected to J12.

### What the updater does

The flash holds two copies of the bitstream, A and B, and a boot header that says which to load.
The updater:

1. refuses to start unless the flash answers and accepts writes,
2. writes copy B, checks its checksum, and points the boot header at B,
3. writes copy A, checks it, and points the header back at A.

A file for another board, or one that isn't DRAMa Free 64 firmware, is refused before anything
is written. A checksum mismatch stops before the boot header moves. If step 2 fails the board is
unchanged (`STOPPED. BOARD IS UNCHANGED.`); if step 3 fails the board already runs the new
firmware from copy B, and running the updater again restores copy A. Each header update takes
about 0.4 s, and those two moments are the only time a power cut could leave the board unable
to start. If an update is interrupted at any other point, run it again and let it finish. If
the board will not start at all, program it over J12.

While the flash is unlocked for an update, the flash port appears at `$CF00` in place of that
byte of RAM. With J13 removed, `$CF00` is ordinary memory.

## Building from source

```
syn/synth.sh                                  # Yosys + nextpnr + icepack -> syn/build/c64ram.bin
python3 updater/mkfirmware.py syn/build/c64ram.bin
acme -f cbm -o updater/out/FLASH.PRG updater/flash.asm
acme -f cbm -DVERBOSE=1 -o updater/out/FLASHDIAG.PRG updater/flash.asm
c1541 -format "drama fw,01" d64 updater/out/DRAMA.D64 \
      -write updater/out/FLASH.PRG flash \
      -write updater/out/FLASHDIAG.PRG flashdiag \
      -write updater/out/FIRMWARE.BIN firmware.bin
python3 updater/check_key.py                  # the updater's unlock key matches the gateware
```

`synth.sh` uses placement seed 15 and fails if the routed design is slower than 57.6 MHz
(the 48 MHz oscillator plus 20 %). The
committed `c64ram.bin` has MD5 `141512ffadf8819e4aefe1b5d1360b11`. `FLASHDIAG` is the same
updater with the flash's ID and status registers printed, for diagnosing a failed update.
