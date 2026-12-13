# Licences

Copyright © 2026 Carl Leach.

DRAMa Free 64 is free for **private and commercial** use: build it, sell it, change it. **Changes
must be shared under the same terms.** If you modify the design, the gateware or the documents
and distribute the result (boards, kits, programmed boards, files), you must make your modified
source available under the same licence. The project uses one licence written for hardware, one
for code and one for documents, all with that rule.

| What | Where | Licence |
|---|---|---|
| Hardware design: schematic, PCB, footprints, 3D models, order files, renders | [`hardware/`](hardware/) (except the jig, below) | [CERN-OHL-W v2](LICENSES/CERN-OHL-W-2.0.txt) |
| Soldering jig: OpenSCAD model and STL | [`hardware/jig/`](hardware/jig/) | [CERN-OHL-W v2](LICENSES/CERN-OHL-W-2.0.txt) |
| Gateware, bitstream, updater and tools | [`rtl/`](rtl/), [`syn/`](syn/), [`updater/`](updater/) | [GPL-3.0-only](LICENSES/GPL-3.0.txt) |
| Documentation | the `*.md` files, unless they say otherwise | [CC BY-SA 4.0](LICENSES/CC-BY-SA-4.0.txt) |
| Footprints taken from KiCad's library and embedded in the board file (the passives, the LEDs, the diodes and the IC packages) | [`hardware/c64ram-revd.kicad_pcb`](hardware/c64ram-revd.kicad_pcb) | CC BY-SA 4.0 with the KiCad library exception (KiCad Libraries Team) |

The bitstream (`syn/build/c64ram.bin`) and the updater disk (`updater/out/DRAMA.D64`) are built
from the GPL sources in this repository, so anyone who distributes them, on a board or as a
file, must also offer that source.

**Not in this repository, with their own licences or owners:**
- The open-source FPGA toolchain (Yosys, nextpnr, IceStorm), used to build the bitstream.
- The ACME cross-assembler and VICE's `c1541`, used to build the updater disk.
- KiCad's 3D models of the surface-mount parts, which the board file refers to by path.
- The datasheets the design was checked against. They belong to their makers.

**Why these three.** CERN-OHL-W is the weakly reciprocal CERN licence: changes to this design
must stay open, but DRAMa Free 64 can be used alongside, or built into, other hardware without
that hardware coming under the licence. GPL-3.0 is stronger for the code: anyone who
distributes the gateware or the updater, changed or not, on a board or as a file, must make its
complete source available under GPL-3.0. "Only" means version 3, not any later version the FSF
may publish, so the terms cannot change without the author. CC BY-SA 4.0 is the share-alike
Creative Commons licence, for the documents.

Source location (CERN-OHL-W v2, section 4.3.d): https://github.com/bitbarista/drama-free-64
