# Building

You only need this to change something, or for the cores that are not supplied
ready-made. Builds were made and checked on macOS; the scripts are plain shell
and Python, with the Gowin path as the main thing to set elsewhere.

## Tools

| For | Tool |
|---|---|
| every core | Gowin EDA (built with 1.9.11.03 Education) |
| every script | Python 3, git, a POSIX shell |
| the menu core | clang and lld with RISC-V support (Homebrew's `llvm@21`, `lld@21`) |
| the system software | the Arm GNU toolchain `arm-none-eabi` (15.3), CMake |

Gowin is found at `/Applications/GowinIDE.app` on macOS. Elsewhere set
`GOWIN_IDE` to the folder that holds `bin/gw_sh`
(`shared/tang/tools/gw_sh.sh`). For the menu's program set `LLVM` and `LLD` if
your clang is somewhere else.

Some build scripts use macOS commands such as `shasum`.

## Once, after cloning

    git submodule update --init --depth 1
    python3 shared/fetch.py          # SD card files used by several cores

Several cores use SD card and SPI modules from the MiSTle projects. Those carry
no licence file, so they are not copied into this repository: `shared/fetch.py`
takes them from the submodules and checks each one.

## A core

Each core's README gives its commands. In general:

    python3 shared/fetch.py <core>   # where its README says so
    cd cores/<core> && ./build.sh

The result is a `.bin` in `out/`; copy it to `<System folder>/boot.core` in your
server folder. Builds take a few minutes each.

Every build checks that timing is met and that the Tang's JTAG pins are left as
JTAG pins; a core without that could never be replaced without a power cycle.

Gowin's builds here are deterministic: the same sources give the same bytes.

Comments in some scripts and sources mention simulations and test benches. Those are not part
of this repository, because they use software that cannot be shared.

## The system software

    system/setup-sdk.sh              # once: the Pico SDK at the right versions
    PICO_TOOLCHAIN_PATH=/path/to/toolchain system/build.sh

### Options of the system software

| Variable | Default | |
|---|---|---|
| `NETWORK_SERVICES=ON` | off | FTP (port 21, any password accepted) and a telnet shell (port 23) on your network. Anyone there can then read and change the card. |
| `MENU_FLASH_WRITE=ON` | off | Lets the box write a newer menu from your server into the Tang's flash, **without asking**, after that menu has started successfully from the card. Without this the newer menu is loaded from the card at each start. Its recovery from an interrupted write has been tested only on a computer. |

A Raspberry Pi Pico 2 W is the only target.

## The release files

`release/tang-cores.tar.gz` holds the cores this repository may distribute in
built form, the menu, and their licence texts. It contains no games and no system
ROMs. `release/SHA256SUMS` lists the checksums. To make it again after building:

    python3 shared/make_release.py

## Adding your own core

A core must speak the MiSTle FPGA Companion's protocol (SPI, on-screen menu,
disk images from the SD card), use the same pins, and leave JTAG alone. Put the
result in a new folder in your server folder as `boot.core`, with games under
`disk/`. `shared/porting/rtl` holds a loader for games that go into memory;
`cores/loader/rtl/companion.v` is a small example of the link.
