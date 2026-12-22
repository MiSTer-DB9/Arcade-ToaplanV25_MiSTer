# Original arcade hardware references

These references document the arcade boards, not the MiSTer implementation.
A cabinet pinout identifies external signals; it is not a schematic of the
game PCB. Of these five families, Knuckle Bash is the only one for which we
have located a public set of board-level circuit drawings.

| Game / board | Manual or schematic | What it can verify |
| --- | --- | --- |
| Batsugun / TP-030 | [Operator settings, four pages (see Manuals)](https://www.arcade-museum.com/Videogame/batsugun) | Operator configuration. For the dual-GP circuit there is a separate hardware lead below. |
| Dogyuun / TP-022 | [Japanese operator manual, four pages (PDF)](https://www.arcade-museum.com/manuals-videogames/D/Dogyuun-Jap.pdf) | Kit reference. A [PCB repair with probe results](https://jammarcade.net/dogyuun-repair-log/) independently identifies U46 and U47 as 8K x 8 video SRAMs addressed by one GP9001; substituting U47 restored boot. This does not identify how the two GPs are mixed. |
| Grind Stormer / V-Five / TP-027 | [Grind Stormer pinout and DIP settings, two pages (PDF)](https://www.arcade-museum.com/manuals-videogames/G/Grind-Stormer.pdf) | Cabinet wiring and switch settings for Grind Stormer. The board photo below is specifically Japanese V-V; it is not a wiring diagram or proof that the regional settings are identical. |
| FixEight / TP-026 | [English operator instructions and CN3 pinout](https://www.toaplan.org/fixeight/fixeight_arcade_manual.html) and [two alternate scans (see Manuals)](https://www.arcade-museum.com/Videogame/fixeight) | For three-player operation, select that game style in test mode. On CN3, pins 1-4 are Up, Down, Left, Right; 5-6 are the action buttons; 7 is P3 Start, 8 ground, and 9 unused. There is no separate coin input on CN3. |
| Knuckle Bash / TP-023 | [Original nine-sheet PCB schematic (PDF)](https://archive.org/download/knucklebashschematicsu1/KnuckleBash-Schematics-U-1.pdf), [archive record](https://archive.org/details/knucklebashschematicsu1), and [Atari TM-386 kit instructions](https://arcadertfm.com/m/kbash) | Use the nine sheets for board signals; use the kit instructions for cabinet installation. |

## Reading the Knuckle Bash drawings

PDF pages count from 1. Page 1 locates parts; 2 is the board overview; 3 is
the 68000 and address decode; 4 is the GP9001 and graphics memory; 5 is the
sound CPU and bus logic; 6 is raster timing and the power amplifier; 7 is
FM/ADPCM and mixing; 8 is palette RAM and RGB; 9 is cabinet I/O.

This is our signal guide for TP-023, not a reproduction of the drawings:

```text
                         +--> U31 status latch --> 68000 raster-status bit 8
GP9001 raw FBLANKZ ------+
                         +--> U46 / U39D -------> BLANKZ clears RGB latches

GP9001 HSYNCZ / VSYNCZ -----> U31 status latch --> 68000 raster-status bits 15 / 14

falling HSYNCZ --> U29 (low nibble) + U28 (high nibble) --> U30 --> status bits 7:0
                   VSYNCZ low: load $EF; otherwise: increment modulo 256
```

Page 6 distinguishes raw blanking from the sync pulses: the game can read
bit 8 independently of either sync bit. Page 8 also shows that both palette
SRAMs share a write strobe. Neither connection is established for the other
four boards by this drawing. The counters load synchronously, on the falling
HSYNCZ edge, not immediately when VSYNCZ changes. U30/U31 capture on assertion
of the counter read select. The scan does not specify the GP's internal
timing for these three output pins.

## Batsugun video evidence

- The [MAME device inventory](https://github.com/mamedev/mame/blob/1ddcb581da648c49696d11b126bcf783379a2bd8/src/mame/toaplan/batsugun.cpp#L461-L463)
  identifies U19 as the logic mixing the two GP9001 outputs:
  `tp030_u19_gal16v8b-15.bin`, 279 bytes, CRC32 `f71669e8`.
  The [original developer discussion](https://mametesters.org/view.php?id=3858)
  records that Quench supplied the board PAL equations, but interpreting
  them was not straightforward. The fuse map is not a schematic: it does not
  tell us which board signal reaches each package pin. Do not assume Dogyuun
  uses the same wiring. The dump is not distributed here.
- In a [Batsugun Special board repair](https://jammarcade.net/batsugun-special-ver-repair-log/),
  probing identified U39/U40 as palette SRAM and U43 as a color-data latch.
  Replacing that latch restored the colors. This establishes component roles,
  not palette access timing.

## Board photographs and reuse

| Local original | Photographer / source | License |
| --- | --- | --- |
| [Batsugun Special Version PCB](Batsugunpcb.jpg) | Robivy64 at English Wikipedia, [original file and history](https://commons.wikimedia.org/wiki/File:Batsugunpcb.jpg) | [CC BY-SA 3.0 Unported](https://creativecommons.org/licenses/by-sa/3.0/), unmodified |
| [V-V PCB (Japanese Grind Stormer)](Grindstormerpcb.jpg) | Robivy64 at English Wikipedia, [original file and history](https://commons.wikimedia.org/wiki/File:Grindstormerpcb.jpg) | [CC BY-SA 3.0 Unported](https://creativecommons.org/licenses/by-sa/3.0/), unmodified |

The photo license applies to those two images, separately from the HDL.
For other board views see the [Toaplan PCB identification gallery](https://toaplan.net/pcb_ident.html).
The linked manuals, schematic scans and repair photographs are not bundled:
we have not verified a redistribution grant for them. For permission to
include original Toaplan material, a starting point is
[TATSUJIN's licensing inquiry](https://www.toaplangames.co.jp/en.html).
