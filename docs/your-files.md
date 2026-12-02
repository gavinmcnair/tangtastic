# Your own games, software and ROMs

Nothing here includes games or system ROMs. You add your own, to a folder that
only your server and your box see. Use software you own or that is free to use.

## The server folder

`server/make_folder.py` creates it with the cores; you add the rest.

    sdcard/                         (the name is only the default)
    ├── loader.bin                  the menu
    ├── loader.sum                  its checksum
    ├── catalog.txt                 list used by the F11 menu's "Load Core"
    ├── Game Boy/                   one folder per system: its name in the menu
    │   ├── boot.core               the core
    │   └── disk/                   your games
    │       ├── Puzzle/             folders become categories
    │       │   └── My Game.gb
    │       └── Another Game.gb
    ├── Commodore 64/
    │   ├── boot.core
    │   ├── disk/
    │   │   └── !BASIC.core         starts the machine with empty drives
    │   └── flash_layout/           ROMs the core reads from the board's flash
    │       └── c1541_cbm_dos_0x200000.bin
    └── _music/                     optional: music for the menu

After changing anything, `core_server.py` publishes it within a few seconds (or
run it with `--publish`).

## Rules

- Every folder at the top becomes a system in the menu, except those whose name
  starts with `_` or `.`.
- A system folder needs `boot.core`, and its games go under `disk/`. Folders
  inside `disk/` can be nested.
- At most **160 entries** in one folder.
- A name must be **under 124 bytes**, and the system name plus the file name
  must still fit a 255-character name on the card (spaces and punctuation count
  three times there).
- A name starting `!` is listed first, shown without the `!`.
- A file ending `.core` (any content) starts the machine with empty drives, for
  its BASIC or desktop.
- Two-disk games for the Amiga, Atari ST, Apple II and Mac: name them
  `Game_a` / `Game_b` or `Game disk1` / `Game disk2`; both are inserted.
- A game is downloaded once and kept on the card in `library/`. If you replace a
  file on the server under the same name, delete the card's copy too.

## Systems

The folder name must be exactly as written: the system software treats some
systems specially by name.

| Folder | Core from | Files used | Needs a ROM of yours in `flash_layout/` |
|---|---|---|---|
| `Amiga 500` | upstream release | `.adf` | `kick13_0x400000.rom` (Kickstart 1.3) |
| `Amstrad CPC` | [build](../cores/cpc/README.md) | `.dsk`, `.cdt`, `.tzx` | `cpc_boot_0x2C0000.rom` |
| `Apple II` | upstream release | `.nib` | |
| `Arcade` | [build](../cores/arcade/README.md) | `.arc` (made from your sets) | |
| `Atari 2600` | upstream release | `.bin`, `.a26` | |
| `Atari ST` | upstream release | `.st` | `tos104uk_0x100000.img` (TOS) |
| `BBC Micro` | [build](../cores/bbc/README.md) | `.ssd`, `.dsd` | `beeb_mmfs_0x600000.rom` |
| `Commodore 16` | upstream release | `.d64`, `.crt`, `.bin`, `.prg`, `.tap` | |
| `Commodore 64` | upstream release | `.d64`, `.crt`, `.prg`, `.tap` | `c1541_cbm_dos_0x200000.bin` (drive ROM) |
| `Donkey Kong` | [build](../cores/arcade/README.md) | `.arc` | |
| `Data East` | [build](../cores/nanodeco/README.md) | `.deco` (made from your MAME sets: [how](../cores/nanodeco/README.md)) | |
| `Game Boy` | here | `.gb`, `.gbc` | |
| `Game Gear` | [build](../cores/sms/README.md) | `.gg` | |
| `Mac` | upstream release | `.vhd` hard disk, floppy images | `mac_plus_rom_0x480000.bin` |
| `Master System` | [build](../cores/sms/README.md) | `.sms` | |
| `Mega Drive` | here | `.md`, `.bin` | |
| `MSX` | [build](../cores/msx/README.md) | `.rom`, `.mx2`, `.dsk` | `nextor_wondertang_0x500000.bin` |
| `NES` | here | `.nes` | |
| `Pac-Man` | [build](../cores/pacman/README.md) | `.arc` (made from your MAME set: [how](../cores/pacman/README.md)) | |
| `PC 286` | here | `.hdd`, `.vhd`, `.img` | |
| `PC Engine` | [build](../cores/pce/README.md) | `.pce` | |
| `Sinclair QL` | here | `.ql`, `.rom` ([how](../cores/ql/README.md)) | |
| `SNES` | upstream release | `.sfc`, `.smc` | |
| `Uzebox` | here | `.uze` (and its card image `.img`) | |
| `Vectrex` | [build](../cores/vectrex/README.md) | `.bin`, `.vec`, `.rom` cartridges | `vectrex_system_0x680000.bin` (the 8 KB system ROM) |
| `VIC-20` | upstream release | `.d64`, `.crt`, `.prg`, `.tap` | |
| `ZX Spectrum` | upstream release or [build](../cores/spectrum/README.md) | `.tap` | |
| `ZX81` | [build](../cores/zx81/README.md) | `.p` | |

[PDP-11](../cores/pdp11/README.md) is experimental, not yet tried on hardware, and is built the same way.

- **here**: the core is in `release/tang-cores.tar.gz`.
- **upstream release**: `python3 server/make_folder.py --upstream` fetches the
  project's own released file and checks it.
- **build**: its licence or contents do not allow a ready-made file here; build
  it from this repository, then copy the result to `<Folder>/boot.core`.

## ROMs in the board's flash

Some cores read a ROM from the Tang's flash. **You never write these yourself, and
you need no computer or flashing tool for them: the box does it.** Put the file in
the system's `flash_layout/` folder on your server (or on the card) with exactly the
name above: the part `_0x......` is the address it is written to. The box downloads
what it needs, checks it, and writes every required ROM of that system into the
flash on its own, so one start of the system sets them all up. When you start a game, the menu compares what the
flash holds. If a file is missing or differs it **asks first**, and writes only if you hold fire or
Enter for two seconds (a gamepad or keyboard must be connected to answer). It leaves
flash that already matches alone, so the question comes only the first time and after
you change a file.

## Where each ROM goes in the flash

The number in each file name is the flash address it is written to. They were chosen
so that **no two overlap**, and the menu (below `0x100000`) is never touched. Only
the range `0x100000` to `0x7FFFFF` is written, in 64 KB blocks, and no one file may be
larger than 4 MB.

| System | From | To | Size used here | File name |
|---|---|---|---|---|
| Atari ST | `0x100000` | `0x12FFFF` | 192 KB | `tos104uk_0x100000` |
| Commodore 64 | `0x200000` | `0x20FFFF` | 64 KB | `c1541_cbm_dos_0x200000` |
| Amstrad CPC | `0x2C0000` | `0x2DFFFF` | 128 KB | `cpc_boot_0x2C0000` |
| Amiga 500 | `0x400000` | `0x47FFFF` | 512 KB | `kick13_0x400000` |
| Mac | `0x480000` | `0x49FFFF` | 128 KB | `mac_plus_rom_0x480000` |
| MSX | `0x500000` | `0x51FFFF` | 128 KB | `nextor_wondertang_0x500000` |
| BBC Micro | `0x600000` | `0x63FFFF` | 256 KB | `beeb_mmfs_0x600000` |
| Vectrex | `0x680000` | `0x68FFFF` | 64 KB (8 KB used) | `vectrex_system_0x680000` |

Sizes are those of the files the cores here were tried with. The Amiga's file fills
its space exactly up to the Mac's start address, so it must not grow; the others have
room. To add a system of your own, pick a start address on a 64 KB boundary in a range
that no row above uses (for example `0x690000` to `0x7FFFFF`), and name its file the
same way. Check first that no core of yours keeps its own data there.

## Saves

NES, Game Boy, Master System, Game Gear and Mega Drive games get a save file in
`saves/` on the card. Open the core's menu (F12) before switching off, so that
the save is written.

## Menu music

Optional. Put `.qoa` files in `_music/`; the name shown in the menu is the file
name. Use music you may use.
