// ---------------------------------------------------------------------------
// DRAMa Free 64 -- soldering jig for the 32 plug pins (Rev C)
//
// Holds all 32 turned pins upright and on-pitch so the board can be lowered
// onto them and soldered, instead of using the C64's own sockets as the
// fixture. Hole positions are taken from hardware/c64ram-revc.kicad_pcb and
// verified against it by gen/check_jig.py -- not from a redrawn dimension.
//
// ⚠ THE REV B JIG DOES NOT FIT REV C. Rev C adds six pins: five Vss pickups
// (J15/J16/J17 at U9/U10/U11 pin 16, J19/J20 at U22/U23 pin 16) and a second
// Vcc contact (J21 at U22 pin 8). None of them lands on a Rev B hole, so the
// old jig would foul all six. It is kept for the Rev B boards in hand.
//
// Only the 0.9 mm plug-pin holes are included. J12 (programming header) and
// J13 (BIST jumper) are 1.0 mm and are ordinary headers -- they are NOT part
// of this jig. See the ASSEMBLY ORDER warning below: they are also in the way.
//
// ⚠ AND REV C DOES NOT FIT THE REV A JIG EITHER, for the same reason: the
// six new pins are on lines neither earlier board used.
//
// Coordinates are BOARD coordinates. Rev B's origin is the board corner, so
// these are the numbers KiCad shows; Rev A's jig carried page coordinates
// offset by (+122.005, +74.990) from these.
//
// The 32 pins lie on seven lines. Rev B needed four; the Vss pickups sit one
// socket-pin pitch (2.54 mm) outboard of the old ribs, so each end of the jig
// gains a second rib, and J21 puts a pin on the bottom edge for the first
// time:
//     left  column  x =  1.735   J1 1-4, J6, J14, J2 1-5
//     right column  x = 51.265   J3 1-4, J5 1-2, J4 1-4
//     top    rib    y =  2.065   J1.1, J15, J16, J17, J3.1      <- new
//     upper  rib    y =  4.605   J1.2, J8, J10, J3.2
//     lower  rib    y = 40.155   J19, J20, J5.1                 <- new
//     bottom rib    y = 42.695   J14, J9, J11, J7, J5.2
//     foot   rib    y = 57.935   J2.5, J21, J4.4                <- new
//
// ⚠ THE PAIRED RIBS MERGE. bar_w is 3.20 mm and the pairs are 2.54 mm apart,
// so y=2.065/4.605 and y=40.155/42.695 each print as one ~5.7 mm band rather
// than two ribs. That is more material than Rev B, and it is also stiffer.
//
// ⚠ ORIENTATION: this is the board's TOP view. The triangular tab is at the
// UPPER LEFT, above J1 pin 1. Lay the jig flat with the tab upper left and it
// matches the board seen from above. The pin field is not symmetric -- the
// left column has 11 pins, the right 10 -- so a mirrored or rotated jig will
// refuse pins rather than mis-place them, but the tab saves you finding out
// the hard way.
//
// ⚠ ASSEMBLY ORDER: PLUG PINS FIRST, J12 AND J13 AFTER. J12 pin 1 sits at
// (12.100, 42.500), 0.195 mm off the y=42.695 rib centreline -- straight
// through the jig -- and Rev C's new foot rib catches J12's LAST pin at
// (12.100, 57.740) the same way, 0.195 mm off y=57.935. Two intersections
// now, same rule. A J12 already soldered holds the board up off the jig and every
// plug pin sits proud and crooked. (Rev A had this too, at 0.030 mm, and it
// was never written down.)
//
// ⚠ MEASURE YOUR PINS before printing. hole_d must fit the END THAT GOES INTO
// THE JIG. If the jig grips the 0.48 mm mating tip, use hole_d ~0.60 and
// print in resin -- FDM will not hold a 0.6 mm hole. If it grips the wider
// body, set hole_d to that diameter plus ~0.1 mm and FDM is fine.
// ---------------------------------------------------------------------------

/* [Fit] */
// ⚠ 1.10 WAS TOO TIGHT. It was the gauge's "best comfortable fit" (2026-08-23),
// but Carl, 2026-10-02: the holes "are too tight" -- raised 0.10 to 1.20, the
// size MOSaic's jig (c64-ice40-6510 hardware/jig/pin_jig.scad) uses for the
// same pin on the same printer.
// 2026-12-13, Carl: match MOSaic's jig (hardware/jig/pin_jig.scad), same pin,
// same printer -- 1.20 -> 1.30 hole, 4.00 -> 4.50 plate, and the lead-in cone
// and flat-face-down print orientation below.
hole_d      = 1.30;
bar_w       = 3.20;   // rib width; must exceed hole_d + 2*wall
thickness   = 4.50;   // guide depth: more = straighter pins, harder to print. MOSaic: pins came through a 4 mm plate

/* [Taper] */
// As MOSaic: straight holes "close up" at the face the pins enter, because the
// jig PRINTS FLAT FACE DOWN (pin-entry face on the bed, feet up -- feet-down
// would need supports) and elephant's foot squeezes the first layers. Each
// hole opens into a cone on that face, lead_d -> hole_d over lead_h; the
// straight guide above it (thickness - lead_h) holds the pin upright. The cone
// overhang is ~22 deg from vertical, so it prints without support.
lead_d      = 2.00;   // opening on the pin-entry face; 2.54 pitch leaves 0.54 between cones
lead_h      = 1.00;

/* [Feet] */
// ⚠ WHY FEET AND NOT A THICKER JIG. Making `thickness` deep enough to swallow
// the pin tail would need no feet at all, and it is the wrong trade: it pays
// for ground clearance in the one parameter that cost a test print to settle.
// `thickness` is not free -- it is the depth of a ~1.1 mm hole in FDM, where
// quality falls off with depth faster than with diameter, which is why
// hole_gauge.scad is printed at the jig's own thickness and says so. `hole_d`
// is therefore not a property of the pin but of THIS pin at THIS depth on THAT
// printer: change `thickness` and the measured hole_d no longer applies, so you
// are back at the gauge. `foot_h` touches none of it. Keeping the two apart
// means a different pin next time is a one-parameter edit, not a re-fit.
// Lesser reasons, in case those ever stop applying: 2 mm across the whole
// frame is ~1400 mm^3 against ~200 mm^3 of feet, for the same clearance;
// deeper holes drag harder on 26 pins at once when the soldered board is
// lifted off; and a full-face slab rocks on whatever swarf is on the bench.
foot_h      = 2.00;   // lifts the jig so pin tips can protrude below. 0 = none
foot_d      = 4.00;
overhang    = 3.20;   // column stub past the end pins, carrying a corner foot

/* [Marking] */
tab         = 4.50;   // orientation tab at the J1.1 corner. 0 = none

/* [Quality] */
$fn         = 48;

// --- pin coordinates, mm, exactly as fabricated (KiCad top view) -----------
// Grouped by reference so this list can be diffed against the board:
//     python3 gen/check_jig.py
J1  = [[ 1.735, 2.065], [ 1.735, 4.605], [ 1.735, 7.145], [ 1.735, 9.685]];
J2  = [for (i=[0:4]) [ 1.735, 47.775 + i*2.54]];
J3  = [[51.265, 2.065], [51.265, 4.605], [51.265, 7.145], [51.265, 9.685]];
J4  = [for (i=[0:3]) [51.265, 50.315 + i*2.54]];
J5  = [[51.265, 40.155], [51.265, 42.695]];
SINGLES = [[ 1.735, 19.845],                        // J6
           [43.645, 42.695],                        // J7
           [15.705,  4.605], [15.705, 42.695],      // J8, J9
           [29.675,  4.605], [29.675, 42.695],      // J10, J11
           [ 1.735, 42.695]];                       // J14
// Rev C: five Vss pickups + the second Vcc contact.
VSS     = [[ 9.355,  2.065],                        // J15  U9  pin 16
           [23.325,  2.065],                        // J16  U10 pin 16
           [37.295,  2.065],                        // J17  U11 pin 16
           [23.325, 40.155],                        // J19  U22 pin 16
           [37.295, 40.155]];                       // J20  U23 pin 16
VCC2    = [[15.705, 57.935]];                       // J21  U22 pin 8
PINS = concat(J1, J2, J3, J4, J5, SINGLES, VSS, VCC2);

// --- ribs: [from, to] ------------------------------------------------------
// The columns run `overhang` past the first and last pin. That stub is not
// there to hold anything -- it is there so a foot can sit at the true corner.
RIBS = [[[ 1.735,  2.065 - overhang], [ 1.735, 57.935 + overhang]],  // left column
        [[51.265,  2.065 - overhang], [51.265, 57.935 + overhang]],  // right column
        [[ 1.735,  2.065], [51.265,  2.065]],                        // top rib
        [[ 1.735,  4.605], [51.265,  4.605]],                        // upper rib
        [[ 1.735, 40.155], [51.265, 40.155]],                        // lower rib
        [[ 1.735, 42.695], [51.265, 42.695]],                        // bottom rib
        [[ 1.735, 57.935], [51.265, 57.935]]];                       // foot rib

// --- feet ------------------------------------------------------------------
// ⚠ THE REV A JIG RESTED ON FOUR FEET THAT DID NOT ENCLOSE IT. They sat at the
// two column mid-points and the centre of each rib -- a kite whose hull left
// the entire bottom edge outside it. Below the lower rib each column runs on
// unsupported for 15.24 mm, carrying six pins on Rev A and five (J2) / four
// (J4) here, and pressing the board down over those pins tipped the jig onto
// them. The top corners were outside the hull too.
//
// So: one foot at each of the four corners, on the overhang stubs, plus one
// mid-span on each of the four sides. The support polygon is now the whole
// frame outline and nothing overhangs it.
//
// Every foot sits in a gap BETWEEN pins -- never under a hole, or the hole
// would be drilled through the foot and a protruding pin tip would land on
// the bench. The asserts below enforce that; they are not a comment.
// ⚠ REV B's TWO RIB FEET NO LONGER FIT. They sat at (22.690, 4.605) and
// (22.690, 42.695), each 2.618 mm from the new pin one pitch outboard (J16 and
// J19) against a 2.85 mm minimum -- the foot would have been drilled into.
// Moved into the clear spans instead, and the new foot rib gets two of its own
// so the bottom edge is carried rather than cantilevered.
FEET = [[ 1.735,  2.065 - overhang], [51.265,  2.065 - overhang],   // top corners
        [ 1.735, 57.935 + overhang], [51.265, 57.935 + overhang],   // bottom corners
        [ 1.735, 31.270],                    // left column, J6 -> J14 gap
        [51.265, 24.920],                    // right column, J3.4 -> J5.1 gap
        [19.500,  4.605], [44.500,  4.605],  // upper rib, J8->J10 and J10->J3.2
        [19.500, 42.695], [33.500, 42.695],  // bottom rib, J9->J11 and J11->J7
        [ 8.700, 57.935], [33.500, 57.935]]; // foot rib, either side of J21

// --- self-checks -----------------------------------------------------------
// These fail the render, not a report nobody reads.
function d2(a, b) = sqrt((a[0]-b[0])*(a[0]-b[0]) + (a[1]-b[1])*(a[1]-b[1]));

// distance from point p to segment [a,b]
function seg_d(p, a, b) =
    let (vx = b[0]-a[0], vy = b[1]-a[1],
         L2 = vx*vx + vy*vy,
         t  = L2 == 0 ? 0 : max(0, min(1, ((p[0]-a[0])*vx + (p[1]-a[1])*vy) / L2)))
    d2(p, [a[0] + t*vx, a[1] + t*vy]);

assert(len(PINS) == 32, "Rev C has 32 plug pins; the list does not.");

// no two holes coincide
assert(len([for (i=[0:len(PINS)-1]) for (j=[0:len(PINS)-1])
            if (i < j && d2(PINS[i], PINS[j]) < 0.01) 1]) == 0,
       "duplicate pin coordinate");

// every hole must be inside a rib, or it is a hole in mid-air
assert(len([for (p = PINS)
            if (min([for (r = RIBS) seg_d(p, r[0], r[1])]) > bar_w/2 - hole_d/2) 1]) == 0,
       "a pin hole is not fully inside a rib");

// the wall between neighbouring holes, and the lead-in cones (as MOSaic)
assert(2.54 - hole_d >= 0.80, "less than 0.8 mm of wall between neighbouring holes");
assert(2.54 - lead_d >= 0.50, "lead-in cones of neighbouring holes nearly meet");
assert(bar_w - lead_d >= 1.00, "lead-in cone too close to the rib edge");
assert(lead_d > hole_d, "the lead-in must be wider than the hole");
assert(thickness - lead_h >= 2.50, "less than 2.5 mm of straight guide left");

// no foot may reach a hole
FOOT_MIN = foot_d/2 + hole_d/2 + 0.30;
assert(len([for (f = FEET) for (p = PINS) if (d2(f, p) < FOOT_MIN) 1]) == 0,
       "a foot overlaps a pin hole -- a pin tip would hit the bench through it");

// every foot must have frame above it
assert(len([for (f = FEET)
            if (min([for (r = RIBS) seg_d(f, r[0], r[1])]) > 0.01) 1]) == 0,
       "a foot is not under a rib");

// --- centre on the origin --------------------------------------------------
xs = [for (p=PINS) p[0]];   ys = [for (p=PINS) p[1]];
cx = (min(xs)+max(xs))/2;   cy = (min(ys)+max(ys))/2;
// KiCad Y runs downward; negate it so the model is a true top view.
function T(p) = [p[0]-cx, -(p[1]-cy)];

module rib(a, b) {
    hull() {
        translate(T(a)) cylinder(d=bar_w, h=thickness);
        translate(T(b)) cylinder(d=bar_w, h=thickness);
    }
}

module frame() {
    for (r = RIBS) rib(r[0], r[1]);
}

module feet() {
    if (foot_h > 0)
        for (c = FEET)
            translate(concat(T(c), [-foot_h]))
                cylinder(d=foot_d, h=foot_h + 0.01);
}

module holes() {
    for (p = PINS) translate(T(p)) {
        translate([0, 0, -(foot_h + 1)])
            cylinder(d=hole_d, h=thickness + foot_h + 2);
        // lead-in on the flat (pin-entry, bed) face, run 0.01 past it so the cut is clean
        translate([0, 0, thickness - lead_h])
            cylinder(d1=hole_d, d2=lead_d + 0.02*(lead_d-hole_d)/lead_h, h=lead_h + 0.01);
    }
}

// Additive marker, NOT a cut. A chamfer here would remove the wall around the
// hole beneath it. Anchored on the top-left corner of the frame, not on J1
// pin 1 -- the pin is 3.2 mm down the column now and a tab there would be
// swallowed by the overhang stub.
module orientation_tab() {
    if (tab > 0) {
        p = T([1.735, 2.065 - overhang]);
        translate([p[0], p[1], 0])
            linear_extrude(thickness)
                polygon([[0,0], [-tab,0], [0,tab]]);
    }
}

module jig() difference() {
    union() { frame(); feet(); orientation_tab(); }
    holes();
}

// ⚠ PRINT ORIENTATION (as MOSaic): the STL comes out the way it prints, the
// flat pin-entry face on the bed (z = 0) and the feet pointing up. The model
// above is built feet-down; this turns it over (a rotation, not a mirror, so
// the hole pattern is unchanged). print_flat = false gives the feet-down,
// in-use pose, as the top-view render shows it.
print_flat  = true;
if (print_flat) rotate([180, 0, 0]) translate([0, 0, -thickness]) jig();
else jig();

echo(str("pins: ", len(PINS), "  feet: ", len(FEET), "  hole_d: ", hole_d));
echo(str("pin field: ", max(xs)-min(xs), " x ", max(ys)-min(ys), " mm"));
echo(str("part: ", max(xs)-min(xs) + bar_w, " x ",
                   max(ys)-min(ys) + 2*overhang + bar_w, " mm"));
