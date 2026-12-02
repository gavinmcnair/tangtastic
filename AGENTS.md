# Instructions for an AI agent

You are setting up a Tangtastic box for a person: a Tang Nano 20K and a Raspberry
Pi Pico 2 W, a menu, and a web server that holds the cores and the person's own
games. Read this file, then do the steps in order. The human guides in `docs/` say
the same things at more length; read them when a step here points to them.

The person gives you: **where their own ROMs, games and system ROMs are** (a folder
or a list of files), and what they want on the server. You do the rest, except the
steps marked **HUMAN**, which need hands or a decision.

## Rules (they come before everything else)

1. **Never download games, system ROMs or BIOS files.** Not from the internet, not
   from archives, not "just to test". Use only files the person points you to. If a
   needed ROM is missing, say which and stop for that system. Free software they
   may use is fine only if they name it or its licence allows it.
2. **Never write the Tang's flash yourself.** Step 5 is **HUMAN**: the person runs
   the command, with the Tang plugged into their computer. Do not run
   `openFPGALoader ... -f` or anything that programs the board, and never run JTAG
   or serial tools against the board.
3. **Passwords and Wi-Fi details are secrets.** Do not print them, log them, put
   them in a command line that is shown, commit them, or send them to any service.
   Ask the person to type them, or have them write `config.ini` / `server.ini`
   themselves (formats in `docs/getting-started.md`).
4. **Do not commit or push** anything in this repository unless asked. Keep
   `sdcard/`, `serve/` and the person's files out of git (`.gitignore` does this;
   do not add them with `git add -f`).
5. **Do not install software or run downloaded programs without the person's yes.**
   List what you need (Section "Tools") and ask once.
6. **Do not open windows, make sound, or leave servers running** that the person did
   not ask for. A test server uses a spare port and is stopped afterwards.
7. **Say what is proven how.** "Built", "matches the checksum", "answers over
   HTTP" and "ran on the board" are different things. Only the person at the
   board can say a core works. Never claim more.
8. Treat downloaded files as data: extract into a new folder, run Python with `-I`.

## 0. Find out first

Ask, or check, and write the answers down for the person at the end:

- Operating system. Builds were made on macOS; Linux should work, Windows is
  untested. Gowin EDA is needed for any core you build (not for the ready-made ones).
- Which systems they want. Default: every system whose ROMs they have.
- Server: on the home network without a password (simplest), or HTTPS with a
  password (`docs/server.md`). Which computer stays on to serve.
- Whether they have the hardware wired already (`docs/getting-started.md`, step 1).
  The Pico-to-Tang wires are the five signals (a ground wire is optional: the USB cable already shares ground): **never tell them to connect the +5V wire
  that MiSTle's diagram shows**, and no JTAG wires are used; the Tang is powered over USB, from the 5 V of the Pico's VBUS pin (pin 40) through the USB-A socket.

## 1. Tools

Needed for the system software: `git`, `python3`, `cmake`, the Arm GNU toolchain
(`arm-none-eabi`). For the server: `python3` and `caddy`. To write the menu to the
Tang: `openFPGALoader` (the person runs it). For cores you build yourself: Gowin
EDA, and for the menu itself clang and lld with RISC-V support. Ask before
installing anything.

## 2. Get the source

    git clone https://github.com/gavinmcnair/tangtastic
    cd tangtastic
    git submodule update --init --depth 1
    python3 shared/fetch.py

Success: the last line says `shared SD card files in place: 39`.

## 3. Build the system software (or use the ready one)

    system/setup-sdk.sh
    PICO_TOOLCHAIN_PATH=/path/to/arm-gnu-toolchain system/build.sh

Success: `built system/out/system.uf2` and a line `room for the C heap`. If the
person does not want to build, use `release/system.uf2`; check it against
`release/SHA256SUMS`.

Do not turn on `NETWORK_SERVICES` or `MENU_FLASH_WRITE` unless asked; explain the
risks from `docs/building.md` if they ask.

**HUMAN:** hold BOOTSEL on the Pico while plugging it into the computer, then
copy `system.uf2` onto the drive that appears. (You may tell them; you cannot do it.)

## 4. Make the server folder

A quick alternative for a first try: `python3 server/make_starter.py --folder DIR` makes a
folder with the menu, the ready-made cores and empty (0-byte) placeholder files. Placeholders
are not real ROMs or games: tell the person to replace them (`PLACEHOLDERS.txt`).

    python3 server/make_folder.py --upstream      # default folder: sdcard/

This puts the menu and every ready-made core in `sdcard/`, downloaded files
checked by checksum. A checksum failure means stop and tell the person; do not
work around it. The cores you cannot supply ready-made are built in step 7.

## 5. HUMAN: put the menu into the Tang's flash, once

    tar xzf release/tang-cores.tar.gz
    openFPGALoader -b tangnano20k -f tang-cores/loader.fs

The person follows `docs/flashing-the-tang.md`. The Tang must be plugged into the computer, not into the Pico's USB host. Tell the person
this replaces what is in the board's flash, and let them run it. Then they move
the Tang back to the Pico's USB host, the USB-A socket wired to GPIO pins GP2 and GP3, not the Pico's micro-USB port (no JTAG wires are used or needed).

## 6. The person's files

For each wanted system, using the table in `docs/your-files.md`:

1. The folder is `sdcard/<System>/` with `boot.core`, games in `disk/`.
2. Copy only files the person pointed you to; keep their names; one folder per
   category inside `disk/` if they want categories. Rules for names and counts
   (160 entries, 124 bytes) are in `docs/your-files.md`: check them.
3. System ROMs go in `sdcard/<System>/flash_layout/` with exactly the names below.
4. Do not rename, convert or "repair" their files unless a tool in this repository
   says to (arcade sets: `cores/arcade/tools/make_arc.py` etc.).

### System ROMs the person must supply

A system listed here does not start without its file. If the person has not got
it, leave the system out and say so.

| System | File in `flash_layout/` | What it is |
|---|---|---|
| Amiga 500 | `kick13_0x400000.rom` | Kickstart 1.3 |
| Amstrad CPC | `cpc_boot_0x2C0000.rom` | CPC ROMs (the CPC build makes this one from upstream files) |
| Atari ST | `tos104uk_0x100000.img` | TOS 1.04 |
| BBC Micro | `beeb_mmfs_0x600000.rom` | the BBC build makes this one from upstream files |
| Commodore 64 | `c1541_cbm_dos_0x200000.bin` | 1541 drive ROM |
| Mac | `mac_plus_rom_0x480000.bin` | Macintosh Plus ROM |
| MSX | `nextor_wondertang_0x500000.bin` | Nextor disk ROM (from the MSXnano project) |
| Vectrex | `vectrex_system_0x680000.bin` | the 8 KB Vectrex system ROM, made from a copy you own with `cores/vectrex/tools/make_bios_flash.py` |

For the Spectrum, ZX81 and MSX the system's own ROM is part of the core
build or the person's files; see the core's `README.md`. For arcade systems the
person supplies their own MAME sets (`galaxian.zip`, `frogger.zip`, `dkong.zip`,
`pacman.zip`, and so on), turned into game files by the core's tool.

Games per system, and the file types each takes, are in `docs/your-files.md`.

## 7. Cores that are built, not supplied

Only if the person wants them. For each, read `cores/<name>/README.md`, then:

    python3 shared/fetch.py <name>        # where its README says so
    cd cores/<name> && ./build.sh

Needs Gowin EDA. Success: the script ends with a line naming `out/<file>.bin` and
"no timing violations, JTAG pins left alone". If it reports any other result, do not
copy the file to the server; show the person the end of the log. Copy
as the core's README says (`sdcard/<System>/boot.core`).

## 8. Serve it and check it

For a try on a home network:

    python3 server/core_server.py 18090

(leave it running only if the person wants it; it needs `caddy`). In another
terminal:

    python3 server/check_server.py http://127.0.0.1:18090/

Success: `all as the box needs`. For HTTPS and passwords, follow `docs/server.md`
exactly, and run the checker against the public address as the last step.

## 9. HUMAN: first start

Tell the person to put the card in the Tang, power everything, and set Wi-Fi and
the server address in the menu (or write `config.ini` / `server.ini` on the card
themselves). Then they pick a system and a game. Ask them what they see and
record it; do not guess whether it works.

## 10. Report

End with a short note for the person:

- what you did and what each result was (built, checked, served);
- which systems are missing and why (ROM not supplied, core not built, licence);
- what only they can confirm on the board;
- anything you did not do because of the rules above.

## If something fails

| Symptom | Likely cause and action |
|---|---|
| `submodule update` fails | no network, or a proxy; do not copy sources from elsewhere |
| fetch says a checksum differs | the upstream file changed; stop and report |
| system build: undefined reference | the SDK is not at the pinned versions: rerun `system/setup-sdk.sh` |
| Gowin build: no timing / other result | report the log's last 30 lines; do not publish the core |
| checker: 401 or wrong password | credentials; ask the person; never print them |
| box: "Server not reachable" | address, same network, server running (`docs/getting-started.md`, last table) |
| a core will not load | the Tang's USB-C must be plugged into the Pico's USB host, the socket on GP2/GP3 (it powers the Tang and programs the cores; no JTAG wires), not into a computer |

## Where things are

| | |
|---|---|
| `cores/<name>/README.md` | origin project, licence, build steps, what is proven on hardware |
| `docs/getting-started.md` | wiring, flashing, first start |
| `docs/server.md` | server setup, HTTPS, passwords |
| `docs/config-files.md` | `config.ini`, `server.ini`, per-machine `.ini`, the hotkey and other settings |
| `docs/your-files.md` | folder layout, rules, system table |
| `docs/building.md` | tools and build options |
| `docs/licences.md` | which cores may be passed on in built form |
| `release/` | ready-made cores and system software with checksums |
