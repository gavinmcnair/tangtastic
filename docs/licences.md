# Licences

This is a record of what was found in each project's files. It is not legal
advice.

## By part

| Part | Licence |
|---|---|
| Server tools, scripts, documents, the menu's own sources | Zero-Clause BSD (`LICENSE`), unless a file header says otherwise |
| `system/firmware` (a fork of [MiSTle-Dev/FPGA-Companion](https://github.com/MiSTle-Dev/FPGA-Companion)) | Apache-2.0, as upstream; third-party folders keep their own |
| `shared/porting/rtl` | GPL-3.0-only (headers) |
| each core | as the project it comes from: `cores/<name>/LICENSE` |

## Cores

| Core | Terms | Built file here |
|---|---|---|
| Menu | own files 0BSD; the built file GPL-3.0 | yes |
| Game Boy | GPL-3.0, MIT boot ROMs | yes |
| Mega Drive | GPL-3.0, BSD parts | yes |
| NES | GPL-3.0 | yes |
| Sinclair QL | GPL-3.0 | yes |
| Uzebox | GPL-3.0-or-later | yes |
| PC 286 | GPL-3.0-or-later, MIT | yes |
| Vectrex, Pac-Man, Data East | GPL-3.0 and BSD parts | not offered ready-made (build it) |
| ZX81 | upstream none; GPL and BSD file headers; Sinclair ROMs inside | no |
| ZX Spectrum | upstream none; non-commercial file; Sinclair ROM inside | no |
| MSX | GPL-3.0 upstream; Panasonic ROMs inside | no |
| BBC Micro | mixed, partly non-commercial | no |
| Amstrad CPC | upstream states none | no |
| PC Engine | parts state none | no |
| Master System / Game Gear | GPL-3.0 with unlicensed and non-commercial parts | no |
| Arcade, Donkey Kong | non-commercial parts, recorded game sound | no |
| PDP-11 | personal, non-commercial use only | no |

## The MiSTle modules

Every core, the menu included, is built with SPI and SD card modules from the
MiSTle projects:

| File | Terms found |
|---|---|
| `mcu_spi.v`, `sd_card.v`, `osd_u8g2.v` (MiSTeryNano, NanoMig) | **no licence file and no header** in those repositories |
| `sd_rw.v`, `sdcmd_ctrl.v` | GPL-3.0 by origin (WangXuan95/FPGA-SDcard-Reader); the copies carry no text |
| `sector_dpram.v` (MiSTeryNano) | a Gowin generator's copyright header |

The unlicensed files are not copied into this repository: they come from the
projects themselves as submodules. Where one of them is changed (by the menu and
the MSX core), only the new lines are kept here (`*.delta`), and
`shared/fetch.py` applies them to the project's own file. Some cores use versions of `mcu_spi.v` and
`osd_u8g2.v` taken from C64Nano, which is a GPL-3.0 repository, and those are
included.

The **built** files in `release/` do contain the unlicensed modules, as the
MiSTle projects' own releases do. Others in the community describe these files as
GPL-3.0-or-later, but nothing from their author here confirms it. If you
redistribute built cores, take that into account.

## System software

The built `release/system.uf2` includes the Raspberry Pi Pico SDK (BSD-3),
TinyUSB (MIT), Pico-PIO-USB (MIT), FreeRTOS (MIT), lwIP (BSD), mbed TLS
(Apache-2.0 or GPL-2.0), the cyw43 driver and BTstack (under the licences
Raspberry Pi grants for use on its Pico W boards; see their files in the SDK),
u8g2 (BSD), FatFs (BSD-style), zlib, and tusb_xinput (MIT). Source and licence
texts are in `system/` and the submodules.
