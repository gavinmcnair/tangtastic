# Settings files on the card

The box reads plain text files from the top folder of the SD card. You can write them
from your computer before the first start, or leave them out and use the menu. Names
and keys are not case sensitive. This page lists what the system software reads; it
was written from its source, and the keys marked "default" are the values used when
the file or the key is missing.

| File | Holds |
|---|---|
| `config.ini` | Wi-Fi, fixed network address, time server, a pad button for the menu |
| `server.ini` | the server's address and login |
| `server_ca.pem` | your own certificate authority, for an HTTPS server that signs for itself |
| `<core>.ini` (for example `nes.ini`) | one machine's settings: default disks, its menu hotkey and the LED |

Anything with a password is readable by whoever holds the card.

## config.ini

Sections are in `[brackets]`; one `name=value` per line. Keys outside a section, and
keys not listed here, are ignored.

    [wifi]
    ssid=YourNetwork
    pass=YourWiFiPassword

    [network]
    mode=dhcp           ; dhcp (default) or manual
    ip=192.168.1.50     ; the next four apply only to mode=manual
    mask=255.255.255.0
    gw=192.168.1.1
    dns=192.168.1.1

    [ntp]
    ip=192.168.1.1      ; time server; the line may be repeated to name several
    timezone=1          ; whole hours from UTC (default 0)

    [menu]
    gamepad_trigger=8   ; a pad button that opens the menu (0 to 11)

| Key | Notes |
|---|---|
| `wifi` `ssid`, `pass` | the Wi-Fi network. Can also be set in the menu |
| `network` `mode` | `dhcp` takes an address from your router. `manual` uses the next four keys; unset ones fall back to 192.168.0.2, mask 255.255.255.0, gateway 192.168.0.1 |
| `network` `dns` | a name server, for manual mode |
| `ntp` `ip` | the box needs the time to check HTTPS certificates; repeat the line for more than one server |
| `ntp` `timezone` | hours added to the time shown |
| `menu` `gamepad_trigger` | buttons 0 to 3 are the pad's main face buttons, 4 to 11 the further ones. Pressing the chosen one opens the same menu as F12. Without this key a pad opens it only by the core's own means |

Removing the file or the key returns the setting to its default.

## server.ini

    url=https://games.example.com/
    user=yourname
    pass=yourpassword

The menu's Network page writes this file for you. Leave out `user` and `pass` for an
open server. See [server](server.md) for the server side, and for `server_ca.pem`.

## A machine's settings file

Each machine's own settings file is named by the machine (the F12 menu's *Save
settings* writes it; the cores' own configuration names `nes.ini`, `gameboy.ini`,
`megadrive.ini`, `bbcmicro.ini`, `msx.ini`, `pc286.ini`, `ql.ini` and so on). You
can also write one by hand. Everything after a `;` on a line is a comment.

    drive 0 = MyDisk.adf    ; the disk or tape to mount at start
    image 1 = Cart.rom      ; a cartridge or other image slot
    var a = 1               ; one of the core's own settings (a letter, then a value)
    option hotkey = 69      ; the key that opens the core's own menu
    option led = 1          ; the Pico's LED: 0 blinks, 1 is on, 2 is off

| Line | What it does |
|---|---|
| `drive N = name` / `image N = name` | the file mounted in that slot when the machine starts. The name is as on the card |
| `var x = n` | sets one of the machine's menu values. The letters and meanings are each core's own: the `config.xml` of the core (in `cores/<name>/`) lists them |
| `option hotkey = n` | the key that opens the core's menu, as a USB keyboard usage code. **Default 69, F12.** This is how to move it if a keyboard or the machine itself needs F12 |
| `option led = n` | the LED on the Pico: 0 blink (default), 1 on, 2 off |

`hotkey` and `led` are put back to their defaults each time you leave a machine.

F11 (the box's system menu) and Shift+F11 cannot be moved. There is no setting to remap
individual keys of the keyboard or the buttons of a pad: the machine's own keys and
the pad mapping come from the core.

## Something not covered here

The cores' own F12 menus hold many more settings (video, sound, joystick ports); *Save
settings* keeps them in that machine's file. Which exist is in each core's `config.xml`.
