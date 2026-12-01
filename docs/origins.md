# Where each core started, and what we offer back

For every core the first commit (or release) we started from is recorded in its
`upstream-changes/origin.txt`, with the origin's licence and how the commit is known.
Where we changed the origin's source, `upstream-changes/` also holds a patch from that
commit to the core as it is here, so the origin's owner can take any of it. Each core's
README lists every enhancement over the original (fixes, speed, menu and Companion
support, sound, input, storage).

"Delta only" means the origin has no licence that lets us republish its text: the file holds
only our own lines and is read by `apply_delta.py` (not by `git apply`). The first hash
shown is the first commit listed in `origin.txt`; a core built from several projects lists
each there.

| Core | First origin | Commit | Patch |
|---|---|---|---|
| [a2600](../cores/a2600/README.md) | MiSTle-Dev/A2600Nano | `705bf7876755` | none (unchanged release) |
| [amiga500](../cores/amiga500/README.md) | MiSTle-Dev/NanoMig | `fb55563a1ffc` | none (unchanged release) |
| [apple2](../cores/apple2/README.md) | MiSTle-Dev/NanoApple2 | `4977e0494235` | none (unchanged release) |
| [arcade](../cores/arcade/README.md) | MiSTer-devel/Arcade-Scramble_MiSTer | `52b7b50711cb` | delta only |
| [atarist](../cores/atarist/README.md) | MiSTle-Dev/MiSTeryNano | `9acd83ed9a59` | none (unchanged release) |
| [bbc](../cores/bbc/README.md) | hoglet67/BeebFpga | `9b73fea2c7b2` | delta only |
| [c16](../cores/c16/README.md) | MiSTle-Dev/C16Nano | `df53a40348cd` | none (unchanged release) |
| [c64](../cores/c64/README.md) | MiSTle-Dev/C64Nano | `b911b628aaaf` | none (unchanged release) |
| [cpc](../cores/cpc/README.md) | jb6128/TangCPCnano | `6743f2c9a784` | delta only |
| [gb](../cores/gb/README.md) | LakoMoor/open-pocket-gbc | `865574cf0c5d` | patch |
| [genesis](../cores/genesis/README.md) | shawnchivers/genthang | `4f7687282e2d` | patch |
| [loader](../cores/loader/README.md) | MiSTle-Dev/MiSTeryNano | `6c641e48691e` | delta only |
| [mac](../cores/mac/README.md) | MiSTle-Dev/NanoMac | `ca607b651141` | none (unchanged release) |
| [msx](../cores/msx/README.md) | RetroSilicon/MSXnano | `38eb7cdce4a2` | patch |
| [nanodeco](../cores/nanodeco/README.md) | danboid/nanodeco | `7610d3471939` | patch |
| [nes](../cores/nes/README.md) | nand2mario/nestang | `5b24a710b176` | patch |
| [pacman](../cores/pacman/README.md) | harbaum/Pacman-TangNano9k | `9498dfd1f8b4` | patch |
| [pc286](../cores/pc286/README.md) | carlosbravoa/286-on-tang-nano20k | `25b778e6ec4c` | patch |
| [pce](../cores/pce/README.md) | terracide303/PCEHeroTN-Beta | `ac9872436a79` | delta only |
| [pdp11](../cores/pdp11/README.md) | MiSTle-Dev/PDP2011Nano | `25e71c679bda` | delta only |
| [ql](../cores/ql/README.md) | pR-0000/NanoQL | `3f8e88c87844` | patch |
| [sms](../cores/sms/README.md) | Schmiddty/SMSTangNano20k | `5684d309f91f` | delta only |
| [snes](../cores/snes/README.md) | MiSTle-Dev/snescore | `5afc720ec2c5` | none (unchanged release) |
| [spectrum](../cores/spectrum/README.md) | MiSTle-Dev/zx-spectrum | `37cc8a05821f` | delta only |
| [uzebox](../cores/uzebox/README.md) | danboid/UzeTang | `8a326962f14b` | patch |
| [vectrex](../cores/vectrex/README.md) | cavnex/mc6809 (one module; the rest is new, written after reading MiSTer's Vectrex core) | `24b7a53cbff1` | patch (mc6809 only) |
| [vic20](../cores/vic20/README.md) | MiSTle-Dev/VIC20Nano | `9089828d8a21` | none (unchanged release) |
| [zx81](../cores/zx81/README.md) | MiSTer-devel/ZX81_MiSTer | `9b24af6d924f` | delta only |
