# DRAMa Free 64: one FPGA in place of the C64's eight 4164 DRAMs

<div align="center">

![License: hardware](https://img.shields.io/badge/hardware-CERN--OHL--W%202.0-blue)
![License: code](https://img.shields.io/badge/code-GPL--3.0--only-blue)
![Platform](https://img.shields.io/badge/platform-Commodore%2064%20(Assy%20250407)-4a3aff)
![FPGA](https://img.shields.io/badge/FPGA-iCE40UP5K-0369a1)
![Board](https://img.shields.io/badge/board-Rev%20D-8b5cf6)
<a href="https://ko-fi.com/bitbarista" target="_blank"><img src="https://img.shields.io/badge/Ko--fi-Support%20the%20Project-FF5E5B?logo=ko-fi&logoColor=white" alt="Support on Ko-fi"></a>

</div>

DRAMa Free 64 replaces all eight 4164 DRAM chips of a Commodore 64 with one small board. It
plugs into sockets in the eight DRAM positions, with no wires and no changes to the
motherboard beyond the sockets themselves.

On the board, a Lattice iCE40UP5K FPGA holds the full 64 KB in its own on-chip SRAM. It
listens to the C64's multiplexed DRAM bus exactly as the 4164s did (RAS, CAS, the eight
multiplexed address lines, write enable and the data line of each chip), latches the row
and column, and answers in time for the CPU and the VIC-II. There is no refresh to do, so
the C64's refresh cycles are simply ignored.

> **Free for private and commercial use.** DRAMa Free 64 is a hobby project, given to the
> community. Build one, sell them, improve them; if you change it, share your changes under the
> same terms (see [Licence](#licence)). If it's useful to you, please consider
> [supporting it on Ko-fi](https://ko-fi.com/bitbarista). It funds the prototypes and test hardware.
>
> **Ordering boards?** Signing up to JLCPCB through [this referral link](https://jlcpcb.com/?from=PBTJYEXOJNFQR) costs you nothing
> extra and earns the project a small credit towards new prototypes.

<div align="center">
  <img src="hardware/render/revd_iso.png" alt="Rev D board, rendered: the iCE40 FPGA, the bus switch and the configuration flash on top, with turned plug pins underneath at the eight DRAM socket positions" width="700">
</div>

## Which C64s

**Only the breadbin motherboard Assy 250407.** The plug pins are placed from that board's own
drill data, so they land in its eight DRAM sockets (U9–U12, U21–U24). The 250425 board
places its DRAM bank differently, and a rigid board cannot fit both, so 250425 machines are
not supported. Check the assembly number printed on your motherboard before you build one.

**The DRAM positions need sockets.** Commodore soldered the 4164s straight to the board, so
all eight have to be desoldered and replaced with 16-pin DIP sockets before DRAMa Free 64 can
be fitted. That is the only motherboard work, and the hardest part of the job.

## What's on the board

| | Part | Job |
|---|---|---|
| U1 | iCE40UP5K-SG48 | the memory: 64 KB in its four SPRAM blocks, clocked from its internal 48 MHz oscillator |
| U2 | SN74CBT16210 bus switch | level translation between the C64's 5 V bus and the FPGA's 3.3 V pins |
| U3, U5 | 74LVC1G17 | Schmitt buffers on RAS and CAS |
| U9 | W25Q16JV | configuration flash, holding two copies of the bitstream |
| U7, U8 | NCP115 3.3 V, ME6211 1.2 V | regulators, powered from the C64's +5 V through the sockets |
| D1, D2, D3 | LEDs | power, bus activity, status code (below) |
| J12 | 7-pin header (optional) | programming the flash with an FT232H |
| J13 | 2-pin jumper (optional) | allows the flash to be rewritten from the C64 |

The board is 53 × 60 mm, two layers, with surface-mount parts on top only. 32 turned plug pins
underneath carry the signals, +5 V and ground; several of them are extra ground and +5 V
contacts taken from otherwise unused socket pins.

### Status LED (D3)

D3 is dark while everything is normal. Otherwise it repeats a code:

| Blinks | Meaning |
|---|---|
| 1 | the flash is unlocked for an update (only while the updater is running) |
| 2 | J13 is fitted: the flash can be rewritten from the C64. Remove the jumper after updating |
| 4 (2 + 2) | the board is configured but sees no RAS: the C64 isn't talking to it |
| 5 (3 + 2) | bus contention: something else drove the data bus while the board did. Stays on until power off |
| 6 | an address line never changes: look at the C64's address multiplexers |
| 7 | a data line never changes |

Codes above 3 are sent as two groups so that they're told apart by their shape.

## Tested

- **In a real C64.** A Rev D board has been in the author's C64 (Assy 250407), in place of
  all eight DRAMs, for several months, and works without a fault.
- **An earlier board (Rev C)** passed a RAM test to its maximum pass count and ran Performers'
  *Next Level*, a demo that leans on the C64's memory timing.
- **In simulation**, against the 2164A-15 timing, the fastest grade Commodore fitted, measured at
  the socket, and against a VIC-II bus pattern generated from the chip's specification:
  badlines, sprite DMA and refresh on every line.
- **Timing:** the routed design reaches 72.96 MHz against its 48 MHz clock.

The board's current draw from the C64's +5 V has not yet been measured; see
[known issues](docs/KNOWN-ISSUES.md).

## Building one

1. **Order the board assembled** from JLCPCB ([referral link](https://jlcpcb.com/?from=PBTJYEXOJNFQR)). [`hardware/jlcpcb-revd/ORDERING.md`](hardware/jlcpcb-revd/ORDERING.md)
   has the files and the settings that matter.
2. **Fit the plug pins** with the 3D-printed jig: [`docs/ASSEMBLY.md`](docs/ASSEMBLY.md).
3. **Program the flash** over J12 with an FT232H: [`docs/PROGRAMMING.md`](docs/PROGRAMMING.md).
   Start `syn/pogo.sh --usb-last` first. It talks you through it hands-free: **seat the probe,
   then plug the programmer's USB in last**.
4. **Fit it.** C64 off, desolder the eight DRAMs, fit sockets, and press the board into them:
   [`docs/ASSEMBLY.md`](docs/ASSEMBLY.md#fitting-it-in-the-c64).

Later firmware updates can be done **from the C64**, from a D64, with J13 fitted:
[`docs/PROGRAMMING.md`](docs/PROGRAMMING.md#updating-from-the-c64).

## What's here

| Folder | Contents |
|---|---|
| [`hardware/`](hardware/) | KiCad schematic and Rev D PCB, schematic PDF, footprints, renders |
| [`hardware/jlcpcb-revd/`](hardware/jlcpcb-revd/) | gerbers, BOM and placement files for JLCPCB, and how to order |
| [`hardware/jig/`](hardware/jig/) | the plug-pin soldering jig (OpenSCAD and STL) |
| [`rtl/`](rtl/) | the Verilog gateware |
| [`syn/`](syn/) | build script, pin and timing constraints, programming scripts, and the built bitstream |
| [`updater/`](updater/) | the C64 firmware updater (6502 assembly) and the `DRAMA.D64` disk |
| [`docs/`](docs/) | assembly, programming and known issues |

The KiCad files were generated by scripts, and some comments in the sources refer to the
project's internal design notes, which aren't published. The files here are complete without
them.

## Related projects

- [**DRAMscope**](https://github.com/bitbarista/dramscope): a memory diagnostic cartridge for any
  C64, which grew out of testing this board.
- [**MOSaic**](https://github.com/bitbarista/mosaic): an FPGA replacement for the 6510 CPU,
  tested together with DRAMa Free 64.

## Support

If DRAMa Free 64 is useful to you, a coffee on Ko-fi is very welcome:

<a href="https://ko-fi.com/bitbarista" target="_blank"><img src="https://ko-fi.com/img/githubbutton_sm.svg" alt="Support on Ko-fi"></a>

New to JLCPCB? Signing up through [this referral link](https://jlcpcb.com/?from=PBTJYEXOJNFQR) also helps: it earns the project
a small credit towards new prototypes, at no cost to you.

## Disclaimer

DRAMa Free 64 is a hobby project, provided as is, without warranty of any kind. Building it and
using it are at your own risk. The author accepts no responsibility for damage to your C64,
its motherboard or original DRAMs (including damage done desoldering them or fitting sockets),
other hardware or data, for personal injury, or for any other loss.

- **Switch the C64 off** before fitting or removing the board, and before connecting a
  programmer to J12 unless you mean to program it in circuit.
- **Check every plug pin is in its socket** before switching on, with J1 in U9 as
  [`docs/ASSEMBLY.md`](docs/ASSEMBLY.md#fitting-it-in-the-c64) describes.
- **Keep your original DRAMs.** With sockets fitted, they can go back in if you ever need them.

The full terms are in the licences below.

## Licence

© 2026 Carl Leach. Free for private and commercial use. **Modifications must be shared under the
same terms**: if you distribute a changed design, gateware or document, its source goes with it
under the same licence.

- **Hardware and jig** ([`hardware/`](hardware/)): [CERN-OHL-W v2](LICENSES/CERN-OHL-W-2.0.txt)
- **Gateware, updater and tools** ([`rtl/`](rtl/), [`syn/`](syn/), [`updater/`](updater/)): [GPL-3.0-only](LICENSES/GPL-3.0.txt)
- **Documentation:** [CC BY-SA 4.0](LICENSES/CC-BY-SA-4.0.txt)

[`LICENSE.md`](LICENSE.md) has the details, including the KiCad library footprints.
