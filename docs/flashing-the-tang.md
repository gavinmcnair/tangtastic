# Flashing the menu into the Tang

The Tang must start with the menu, because the Pico reads the SD card and loads
every other machine through it. You write the menu into the Tang's flash **once**,
with a free tool called openFPGALoader. After that the Pico (and your server) take
over; you do not need this again unless the flash is wiped.

You need: the Tang, its USB-C cable, and a computer. Not the Pico.

## 1. Get the menu file

Either of these gives you the same `loader.fs`:

- **Download:** `tangtastic-tang-menu-15.fs` from the
  [releases page](https://github.com/gavinmcnair/tangtastic/releases)
  (checksum in the `.sha256` file beside it).
- **From a clone of this repository:** `tar xzf release/tang-cores.tar.gz`, then
  use `tang-cores/loader.fs`.

## 2. Install openFPGALoader

| System | How |
|---|---|
| macOS | `brew install openfpgaloader` |
| Debian, Ubuntu | `sudo apt install openfpgaloader` |
| Arch | `sudo pacman -S openfpgaloader` |
| Windows | a release build from the [project page](https://github.com/trabucayre/openFPGALoader/releases), or MSYS2; the Tang's USB interface usually needs the WinUSB driver (Zadig) |

Linux: if the tool says it cannot open the device, install the project's udev
rules (`99-openfpgaloader.rules`) or run it with `sudo` once.

## 3. Plug the Tang into your computer

Use the Tang's USB-C port and a data cable. Unplug it from the Pico first. Then
check the tool sees it:

    openFPGALoader -b tangnano20k --detect

It should report a Gowin chip. If it finds nothing, try another cable or port.

## 4. Try it without changing anything (optional)

    openFPGALoader -b tangnano20k tang-cores/loader.fs

This loads the menu into the chip's memory only. Connect a screen and the menu
appears (with no Pico it says it is waiting for the SD card). Power off and it is
gone, and the flash is untouched.

## 5. Write it into the flash

    openFPGALoader -b tangnano20k -f --verify tang-cores/loader.fs

(`-f` means write to flash; `--verify` reads it back.) This **replaces what the
start of the Tang's flash holds**, such as an earlier core you had put there. Wait
for it to finish, then unplug and plug the Tang in again: the menu starts by itself.

Gowin's own Programmer does the same job if you prefer a window.

## 6. Put it back

Plug the Tang's USB-C into the Pico's USB host, the USB-A socket on GP2/GP3 (see
[getting started](getting-started.md), step 1), put the card in, and carry on with
step 5 there.

## If it goes wrong

| You see | Try |
|---|---|
| `--detect` finds nothing | a data cable, another port, unplug the Pico side |
| permission denied (Linux) | the udev rules, or `sudo` |
| verify fails | run step 5 again |
| no picture after writing | unplug and replug the Tang; check the HDMI cable; run step 4 to see whether the file itself shows a menu |
