# Ordering Rev D from JLCPCB

The files here are ready for JLCPCB's PCB + assembly service. The board's surface-mount parts are
all in the BOM; the plug pins, J12 and J13 are fitted by hand afterwards
([assembly](../../docs/ASSEMBLY.md)).

| File | Upload as |
|---|---|
| [`c64ram-gerbers.zip`](c64ram-gerbers.zip) | the Gerber files (copper, mask, paste, silkscreen, outline, drill) |
| [`c64ram-bom.csv`](c64ram-bom.csv) | the bill of materials, with JLC part numbers |
| [`c64ram-cpl.csv`](c64ram-cpl.csv) | the placement (CPL) file |

[`SOURCE`](SOURCE) records which board file the order files were made from (by its MD5).

## Settings

| Setting | Value |
|---|---|
| Layers | 2 |
| Thickness | 1.6 mm |
| Copper | 1 oz |
| Surface finish | **ENIG**: change it from the default HASL |
| Assembly | top side only |
| PCBA type | Economic is fine |

Everything else can stay at the default.

## What the files contain

- Board 53 × 60 mm.
- Plated holes: 375 vias at 0.3 mm, 32 plug-pin holes at 0.9 mm, and 9 header holes (J12, J13)
  at 1.0 mm.
- No through-hole parts in the BOM: the pins and headers are not assembled by JLCPCB.

U2, the SN74CBT16210 bus switch, is sometimes short of stock. Check it before ordering.

New to JLCPCB? Signing up through [this referral link](https://jlcpcb.com/?from=PBTJYEXOJNFQR)
earns the project a small credit towards new prototypes, at no cost to you.
