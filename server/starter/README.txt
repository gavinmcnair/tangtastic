TANGTASTIC SERVER STARTER
=========================

This folder is what the box downloads from: the menu (loader.bin), a core for each
of the systems included, and EMPTY placeholder files where YOUR OWN games and system
ROMs go. Nothing here is a real game or ROM. Read PLACEHOLDERS.txt, and replace the
empty files before expecting those systems to run.

Start a server (pick one). Both serve this folder to your home network on port 18090.

1. The simplest, with only Python 3 (any computer), run inside this folder:

       python3 -m http.server 18090

   It works for a home network without a password. It sends every file whole and
   has no password.

2. The one the project uses, with Caddy installed, from a copy of the repository
   (https://github.com/gavinmcnair/tangtastic), with this folder anywhere:

       python3 server/core_server.py 18090 --directory /path/to/this/folder

   It also sends compressed copies and tells the box what has changed, which makes
   downloads faster, and it publishes files you add while it runs. It can be put
   behind HTTPS with a password: docs/server.md.

Then, on the box: Settings, Network, enter the address of the computer running the
server, for example  http://192.168.1.50:18090/   (the box tries http://tang.local:18090/
if you set nothing, so a computer named "tang" needs no address typed).

Adding systems that are not in this folder: from the repository,

       python3 server/make_folder.py --upstream --folder /path/to/this/folder

fetches the cores that other projects publish. Everything the systems need, and
what each file type is, is in docs/your-files.md.
