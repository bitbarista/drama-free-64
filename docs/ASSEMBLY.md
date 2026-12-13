# Assembly

The board comes from the assembler with every surface-mount part fitted. You add the 32 plug
pins underneath and, if you want them, the J12 programming header and the J13 jumper.

## What you need

- The assembled Rev D board ([ordering](../hardware/jlcpcb-revd/ORDERING.md)).
- **32 turned (machined) pins**, cut from 2.54 mm turned-pin header strip. Turned pins are the
  round ones that mate with a DIP socket; the square pins of ordinary header strip will spread
  the C64's socket contacts.
- The soldering jig, 3D-printed from [`hardware/jig/pin_jig_revc.stl`](../hardware/jig/pin_jig_revc.stl).
  It was drawn for Rev C, and the Rev D pins are in the same places, so it fits Rev D unchanged.
- Optional: a 7-way 2.54 mm pin header for J12, and a 2-way header with a jumper link for J13.

## The jig

The jig holds all 32 pins upright, on the exact positions of the 250407's sockets, so the board
can be lowered onto them and soldered. Without it the pins have to be soldered with the board
sitting in the C64's own sockets.

The holes are 1.30 mm in a 4.5 mm plate, the same as MOSaic's jig, sized for the body of a
common turned pin on an FDM printer. Each hole opens into a 2 mm lead-in cone on the face the
pins go in. The STL is oriented to print that face down on the bed, feet up, with no supports;
the cone keeps the squashed first layers clear of the pins. **Measure your pins first.** The notes at the top of
[`pin_jig_revc.scad`](../hardware/jig/pin_jig_revc.scad) say how to change `hole_d` if yours
differ, and the jig can be regenerated in OpenSCAD.

The triangular tab marks the J1 pin 1 corner. Laid flat with the tab at the upper left, the jig
matches the board seen from above. The pin pattern isn't symmetric, so a jig turned the wrong
way refuses pins rather than misplacing them.

## Fitting the plug pins

1. **Plug pins first, J12 and J13 after.** Two of J12's pins land on the jig's ribs, so a J12
   that is already soldered holds the board up off the jig and every plug pin ends up proud and
   crooked.
2. Cut the strip into single pins and drop one into each of the 32 holes.
3. Lower the board onto the pins, component side up, with J1 over the tab. Each pin comes up
   through its plated hole.
4. Solder two opposite corner pins, check the board sits flat on the jig, then solder the
   rest from the top.
5. Lift the board off the jig and inspect every joint.
6. Fit J12 and J13 now if you want them.

## Fitting it in the C64

1. **C64 off and unplugged.**
2. The eight 4164s at U9–U12 and U21–U24 are normally soldered to the motherboard. Desolder
   them and fit a 16-pin DIP socket in each position, notch the same way round as the chip it replaces. Keep the
   DRAMs.
3. Orientation: **J1 goes into U9's socket** (pins 1–4) and J2 into U21's; J3 and J4 go into
   the other end of the bank, U12 and U24 (pins 16 downwards). The notch of each socket marks
   its pin 1.
4. Line every pin up with its socket hole and press the board down evenly.
5. Switch on. D1 (power) lights. D3 stays dark when all is well; if it blinks, count the
   blinks and see the table in the [README](../README.md#status-led-d3).

To go back to the original RAM, pull the board out evenly and plug the DRAMs into the sockets.
