# Setting up a server

The box fetches everything from a web server that you run: the menu, the cores,
your games, and any ROMs your cores need. What goes into the folder is described
in [your files](your-files.md).

## Quick start: the server starter

The fastest way to see the menu is the **server starter**, `tangtastic-server-starter.tar.gz`
on the [releases page](https://github.com/gavinmcnair/tangtastic/releases) (or make it
with `python3 server/make_starter.py --tar starter.tar.gz`). It is a ready server folder:

- the menu and the six cores that may be shipped ready-made (Game Boy, Mega Drive, NES,
  PC 286, Sinclair QL, Uzebox);
- **empty (0-byte) placeholder files** where your own games and system ROMs go. They are
  not real files: replace each with your own copy under the same name, or delete it.
  `PLACEHOLDERS.txt` in the folder lists them all. The box writes the real ones
  into the Tang's flash itself, once you replace them. A system ROM that is still empty
  stops that system with "A NEEDED FILE IS NOT ON THE CARD".

Unpack it and start a server inside the folder. The simplest, with only Python 3:

    tar xzf tangtastic-server-starter.tar.gz
    cd tangtastic-server
    python3 -m http.server 18090

or the project's own server, which also sends compressed copies and notices files you
add while it runs (needs Caddy; run from a clone of this repository):

    python3 server/core_server.py 18090 --directory /path/to/tangtastic-server

Plain `python3 -m http.server` passes `server/check_server.py` apart from one harmless
line: it answers a write attempt with 501 where the checker expects 405.
Add the other systems with `python3 server/make_folder.py --upstream --folder /path/to/tangtastic-server`.
The rest of this guide is the longer set-up.

For the longer set-up you need [Caddy](https://caddyserver.com) 2.8 or later and Python 3.

## How it works

`server/core_server.py` keeps a *published copy* of your folder:

    sdcard/            you edit this
    serve/root/        made from it: the same files, plus a list for each folder,
                       a tag for change checks and compressed copies

The web server serves `serve/root`. Never edit anything under `serve/`.

    python3 server/core_server.py 18090     # publish, serve, keep publishing changes
    python3 server/core_server.py --publish # publish once and stop
    python3 server/core_server.py --check   # verify the published copy

Links inside `sdcard/` are followed, so a folder of games you keep elsewhere can
be linked in.

## A. On your home network, no password

    python3 server/core_server.py 18090

Plain HTTP, no login: anyone on your network can read the files. Never forward
this port on your router.

Point the box at `http://<computer-name>.local:18090/`. If the computer is named
`tang`, that is the address the box already asks.

## B. With a password, over HTTPS, on your home network

1. Publish, and copy the result to the server machine (or run Caddy on the same
   one):

        python3 server/core_server.py --publish
        rsync -rt serve/root/ you@server:/srv/tang/

2. Make the password file. It asks for the name and password and stores only a
   hash:

        sudo sh server/set_password.sh /etc/caddy/tang-auth/tang.users

3. Use `server/Caddyfile.home` as the server's Caddyfile. Change
   `tangserver.local` to the name of that machine (or set `TANG_NAME`).
   `TANG_ROOT` and `TANG_AUTH_DIR` change the two folders.

4. Caddy signs its own certificate here, so the box needs that authority's
   public certificate on its card:

        sh server/export_root.sh /path/to/the/sd/card

   This makes `server_ca.pem`. The private key stays on the server.

## C. Under a public name

You need a name that points at your connection, and ports 80 and 443 forwarded
to the server.

1. Publish and copy as above.
2. `sudo sh server/set_password.sh /etc/caddy/tang-auth/tang.users`
3. Use `server/Caddyfile.public`, with your name in place of
   `games.example.com` (or set `TANG_NAME`). Caddy gets the certificate itself.

## The password

User name: letters, digits, `.`, `_` and `-`, at most 47. Password: 12 to 63
ordinary keyboard characters. Make it long and random: nothing limits guessing.
To change it run `set_password.sh` again and reload Caddy. Do not edit the file
by hand: a line that is not a hash can stop Caddy loading its configuration.

With no password file, or an empty one, `Caddyfile.home` and `Caddyfile.public`
refuse everything.

The box sends the password only to the address it was typed for. Over plain
`http://` it can be read on the way, so use HTTPS whenever there is a password.

## Check it

    python3 server/check_server.py https://games.example.com/
    python3 server/check_server.py https://tangserver.local/ --cacert server_ca.pem

It asks for files the way the box does and says what the box would make of the
answers. Read only.

## Rules for any other web server or proxy

Caddy is what these files are written for. Anything else must:

- answer `GET` with `Content-Length` (no chunked replies, no on-the-fly
  compression);
- keep the whole reply header under 1 KB;
- serve each folder's `.index.html` as the folder's page;
- send `X.gz` for `X` only to a request that accepts gzip;
- use TLS 1.2 or later.

Behind a proxy or CDN the supplied Caddyfiles send whole files, because some
proxies unpack a compressed reply and drop its length.

The box needs to know the time for HTTPS. It asks a time server on your network
or a public one; `config.ini` may name one:

    [ntp]
    ip=192.168.1.1

## Updating a remote server

    python3 server/core_server.py --publish
    rsync -rtn --delete serve/root/ you@server:/srv/tang/    # shows what would change
    rsync -rt  --delete serve/root/ you@server:/srv/tang/    # does it

Read the first command's list before running the second: `--delete` removes
whatever the server holds that your folder does not.

## What you serve is your responsibility

A password keeps strangers out; it gives nobody the right to a copy. Serving
commercial games or ROMs to other people is distributing them. Keep your folder
to what you are entitled to share, and remember that disk images can hold your
own files and saves.
