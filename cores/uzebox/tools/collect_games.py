#!/usr/bin/env python3
"""collect_games.py UPSTREAM_GAMES_DIR UZEBOX_REPO_DIR

Run once (python3 -I) on the downloaded repositories (not kept: clone those in
games_held/repositories.txt again at the commits given): copies the chosen games,
their data files and licence texts into games/, with games/manifest.json saying
where each came from. tools/deploy_games.py makes deploy/Uzebox/disk from it."""
import hashlib
import json
import pathlib
import shutil
import struct
import subprocess
import sys
import zlib

root = pathlib.Path(__file__).resolve().parent.parent
up = pathlib.Path(sys.argv[1]).resolve()
official = pathlib.Path(sys.argv[2]).resolve()
out = root / "games"

PLAYER = "nicksen782_OnlineUzeboxPlayer"
REPOS = {
    PLAYER: "https://github.com/nicksen782/OnlineUzeboxPlayer",
    "artcfox_bugz": "https://github.com/artcfox/bugz",
    "artcfox_circuit": "https://github.com/artcfox/circuit",
    "artcfox_laser": "https://github.com/artcfox/laser",
    "artcfox_laser2": "https://github.com/artcfox/laser2",
    "HWHardsoft_Pipes": "https://github.com/HWHardsoft/Pipes",
    "lawrencebrooks_iros": "https://github.com/lawrencebrooks/iros",
    "Jubatian_foad": "https://github.com/Jubatian/foad",
}


def commit(d):
    return subprocess.run(["git", "-C", str(d), "rev-parse", "HEAD"], check=True,
                          capture_output=True, text=True).stdout.strip()


OFFICIAL = ("GPL-3.0",
            "source in the official Uzebox repository (github.com/Uzebox/uzebox, "
            "demos/{}), whose licence is gpl-3.0.txt")
WIKI = ("GPL-3.0-or-later (code), media CC BY-SA 3.0 as the wiki states",
        "uzebox.org wiki page of the game, seen only as a web search excerpt")


def own(repo, licence="GPL-3.0", how="LICENSE file"):
    return (licence, f"{how} in the author's repository github.com/{repo}")


# disk name, author, repository, path in it, (licence, evidence), data files
G = []


def g(name, author, repo, path, lic, data=()):
    G.append((name, author, repo, path, lic, data))


def p(folder, file):
    return f"games/{folder}/{file}"


g("2048", "Hartmut Wendt", PLAYER, p("100_2048", "2048.uze"), own("HWHardsoft/2048"))
g("Block Boy", "Lee Weber (D3thAdd3r)", PLAYER, p("216_Block_Boy", "BLOCKBOY.UZE"),
  ("GPL-3.0-or-later", "licence header of BlockBoy/BlockBoy.c in github.com/weber21w/uzebox-weber"))
g("Bugz", "Matt Pandina", "artcfox_bugz", "default/bugz.uze", own("artcfox/bugz"))
g("Chess", "Martin Sustek", PLAYER, p("116_Chess_4_Uzebox", "chess4uzebox.uze"),
  (OFFICIAL[0], OFFICIAL[1].format("chess4uzebox")))
g("Circuit Puzzle", "Matt Pandina", "artcfox_circuit", "default/circuit.uze",
  own("artcfox/circuit", "GPL-3.0-or-later", "licence header of circuit.c"))
g("Controller Tester", "Flavio Zavan", PLAYER, p("119_controller_tester", "controller-tester.uze"),
  (OFFICIAL[0], OFFICIAL[1].format("ControllerTester")))
g("Flight of a Dragon", "Sandor Zsuga (Jubatian)", "Jubatian_foad", "_bin_/foad.uze",
  own("Jubatian/foad", how="LICENSE and README"))
g("Frog Feast", "Lee Weber (D3thAdd3r)", PLAYER, p("194_Frog_Feast", "FRGFEAST.UZE"),
  own("weber21w/uzebox-frog-feast"))
g("G-Force", "Mapes", PLAYER, p("203_G_Force__wip_", "g-force.uze"), WIKI)
g("Game of Life", "Alec Bourque", PLAYER, p("128_Game_of_Life", "gameoflife.uze"),
  (OFFICIAL[0], OFFICIAL[1].format("GameOfLife")))
g("Gorillas", "Hartmut Wendt", PLAYER, p("129_Gorillas", "gorillas.uze"), own("HWHardsoft/Gorillas"))
g("Happy Easter", "Hartmut Wendt", PLAYER, p("191_Happy_Easter", "easter.uze"),
  own("HWHardsoft/Happy-Easter"))
g("Iros", "Lawrence Brooks", "lawrencebrooks_iros", "src/default/Iros.uze", own("lawrencebrooks/iros"))
g("Lander", "Hartmut Wendt", PLAYER, p("133_Lander", "lander.uze"), own("HWHardsoft/Lander"))
g("Laser Puzzle", "Matt Pandina", "artcfox_laser", "default/laser.uze", own("artcfox/laser"))
g("Laser Puzzle II", "Matt Pandina", "artcfox_laser2", "default/laser2.uze", own("artcfox/laser2"))
g("Maze", "Clay Cowgill", PLAYER, p("136_Maze", "maze.uze"), (OFFICIAL[0], OFFICIAL[1].format("Maze")))
g("Megatris", "Alec Bourque", PLAYER, p("139_Megatris", "megatris.uze"),
  (OFFICIAL[0], OFFICIAL[1].format("Megatris")))
g("Pipes", "Hartmut Wendt", "HWHardsoft_Pipes", "default/pipes.uze",
  ("GPL-3.0-or-later", "licence header of Pipes.c in github.com/HWHardsoft/Pipes; uzebox.org wiki"))
g("Snake", "Charlie Green", PLAYER, p("223_Snake___Bytesquid_", "Snake.uze"),
  own("charliegreen/snake", "MIT"))
g("Toorums Quest", "Lee Weber (D3thAdd3r), after Petri Hakkinen", PLAYER,
  p("207_Toorum_s_Quest", "TOORUMSQ.UZE"), own("weber21w/uzebox-toorums-quest"),
  (("TOORUMSQ.DAT", p("207_Toorum_s_Quest", "TOORUMSQ.DAT")),
   ("_HISCORE.DAT", p("207_Toorum_s_Quest", "_HISCORE.DAT"))))
g("Uze Kickers", "GOSMA", PLAYER, p("199_Uze_Kickers", "Uzekickers.uze"), WIKI)
g("Uze Snakes", "Flavio Zavan", PLAYER, p("158_Uze_Snakes", "uze-snakes.uze"),
  own("flaviozavan/UzeSnakes", "GPL-3.0 (code), media CC BY / CC BY-SA", "gpl.txt and media-licenses.txt"))
g("Uzepede", "Christian Garbs", PLAYER, p("161_Uzepede", "uzepede.uze"),
  own("mmitch/uzepede", "GPL-3.0-or-later", "README and source header"))
g("Whack-a-Mole", "Alec Bourque", PLAYER, p("165_Whack_A_Mole", "whack-a-mole.uze"),
  (OFFICIAL[0], OFFICIAL[1].format("Whack-a-Mole")))
g("Zombienator", "Peter Hedman", PLAYER, p("168_Zombienator", "zombienator.uze"),
  (OFFICIAL[0], OFFICIAL[1].format("Zombienator")))
g("Zooming Secretary", "Lee Weber (D3thAdd3r); original game by Pinwizz and Shiru (CC BY, as its screen says)", PLAYER,
  p("221_Zooming_Secretary", "ZoomingSecretary.uze"), own("weber21w/uzebox-zooming-secretary"))


def hex_to_uze(text, title):
    mem, top, base = bytearray(b"\xff" * 61440), 0, 0
    for line in text.split():
        n, a, t = int(line[1:3], 16), int(line[3:7], 16), int(line[7:9], 16)
        d = bytes.fromhex(line[9:9 + 2 * n])
        if t == 0:
            for i, b in enumerate(d):
                if base + a + i < 61440:
                    mem[base + a + i] = b
                    top = max(top, base + a + i + 1)
        elif t == 2:
            base = int.from_bytes(d, "big") << 4
        elif t == 4:
            base = int.from_bytes(d, "big") << 16
        elif t == 1:
            break
    prog = bytes(mem[:top])
    h = bytearray(512)
    h[0:8] = b"UZEBOX\x01\x00"
    struct.pack_into("<I", h, 8, len(prog))
    h[14:14 + len(title)] = title.encode()
    struct.pack_into("<I", h, 0x14E, zlib.crc32(prog))
    return bytes(h) + prog


manifest = []
for name, author, repo, path, (licence, evidence), data in G:
    src = up / repo / path
    blob = src.read_bytes()
    note = ""
    if path.endswith(".hex"):
        blob = hex_to_uze(blob.decode("ascii"), name)
        note = "made into a .uze from the Intel HEX file (header added)"
    elif blob[:6] != b"UZEBOX":
        size = struct.unpack_from("<I", blob, 8)[0]
        if size != len(blob) - 512:
            raise SystemExit(f"{name}: not a .uze file")
        blob = b"UZEBOX\x01\x00" + blob[8:]
        note = "the file had no UZEBOX mark in its header; the mark was put in"
    folder = out / name
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "game.uze").write_bytes(blob)
    files = []
    for card_name, data_path in data:
        shutil.copyfile(up / repo / data_path, folder / card_name)
        files.append(card_name)
    manifest.append({
        "name": name, "author": author, "licence": licence, "evidence": evidence,
        "file_from": f"{REPOS[repo]} at {commit(up / repo)[:12]}, {path}",
        "sha256": hashlib.sha256(blob).hexdigest(), "data": files, "note": note})

# licence texts
lic = out / "licences"
lic.mkdir(exist_ok=True)
shutil.copyfile(official / "gpl-3.0.txt", lic / "GPL-3.0.txt")
shutil.copyfile(up / "charliegreen_snake" / "LICENSE", lic / "MIT-snake.txt")
shutil.copyfile(up / "flaviozavan_UzeSnakes" / "media-licenses.txt", lic / "UzeSnakes-media.txt")
(out / "manifest.json").write_text(json.dumps(manifest, indent=1) + "\n")
print(f"{len(manifest)} games")
