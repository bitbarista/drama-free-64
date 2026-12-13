# Known issues

- **The +5 V current draw hasn't been measured.** The board takes its power from the C64's +5 V
  through the DRAM sockets, in place of the eight 4164s. It has run in the author's C64 for
  months, but the figure itself is still to be measured.
- **Assy 250407 only.** The plug pins match that motherboard's DRAM sockets. The 250425 board's
  DRAM bank is laid out differently and the board doesn't fit it.
- **Don't leave J13 fitted.** While it is fitted, any program on the C64 can unlock and rewrite
  the configuration flash. D3 blinks twice, repeatedly, to remind you. Remove it after updating.
- **An interrupted update.** If the power goes off during an update, run the updater again and
  let it finish. If the board doesn't start at all, program it over J12
  ([programming](PROGRAMMING.md)).
- **Programming in the C64 crashes it.** Programming over J12 with the C64 on resets the FPGA,
  and the C64 loses its memory. Power-cycle it afterwards.
- **A programmer on J12 blocks updates from the C64.** The FT232H shares the flash's SPI lines.
  Unplug it before running the updater.
- **The PCB's title block says Rev A.** The board is Rev D (the schematic says so); only the
  text in the PCB file's title block is out of date. It doesn't appear on the copper or the
  silkscreen.
