<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Toaplan_V25_Dark.png">
  <img src="Toaplan_V25_Light.png" alt="Toaplan V25" height="300">
</picture>


#
|Title                                            |
|--------------|
| [**FixEight**](https://en.wikipedia.org/wiki/FixEight) |
| [**Dogyuun**](https://en.wikipedia.org/wiki/Dogyuun) |
| [**Grind Stormer - V-Five**](https://en.wikipedia.org/wiki/Grind_Stormer) |
| [**Knuckle Bash**](https://en.wikipedia.org/wiki/Knuckle_Bash) |
| [**Batsugun / Special Version**](https://en.wikipedia.org/wiki/Batsugun) |

**This core adds `[MD]` to the MRA names, allowing them be installed alongside any future versions**

## Development

This is a combined core of all the Toaplan 2 arcade boards that use the NEC V25 chip for sound. Thanks to Wickerwaka's exhaustive work on the [nuv35](https://github.com/wickerwaka/nuV35), the v25 chip in this core is very accurate.

Codex and Claude were used throughout this refactoring. If that bothers you, and you'd rather not engage with it, add this to your `downloader.ini` file under the `[mister]` category:

```ini
filter = !arcade-toaplanv25
```

_If you have a board for one of the games in this core, and want to help improve it, please get in touch!_

### Save states

Standard arcade save states based on wickerwaka's [TaitoF2 core](https://github.com/MiSTer-devel/Arcade-TaitoF2_MiSTer).

### High score saving

High scores are saved automatically to `config/nvram/<MRA name>.nvm` when the OSD is opened and `Autosave Scores` is set to **ON**.

## Modules
| Module | Author | URL |
|---|---|---|
| fx68k | Jorge Cwik | https://github.com/ijor/fx68k |
| nuV35 (D2 V25 adaptation) | Copyright (C) 2026 Martin Donlon (wickerwaka) | https://github.com/wickerwaka/nuV35 |
| IKAOPM | Sehyeon Kim | https://github.com/ika-musume/IKAOPM |
| ikautil_SDRAM | Sehyeon Kim | https://github.com/ika-musume/ikautil_SDRAM |
| JT6295 | Jose Tejada | https://github.com/jotego/jt6295 |
| GP9001 and text components | RaizingMD contributors | https://github.com/MiSTer-devel/Arcade-RaizingMD_MiSTer |
| V25 opcode tables | Quench, Yochizo, David Haywood | https://github.com/mamedev/mame |

## Thanks
- Jorge Cwik, Daniel Wallner, Mike J, Sorg, Raki, JT, Wickerwaka, Quench, Yochizo, David Haywood, Zakk and everyone else who contributed code or tests for this core
- The MiSTer community who have unending tolerance for my slop

Say "Hi" to your mother for me.
