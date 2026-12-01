// How the loader core (loader/ in the project) and the Pico talk about folders
// and launches: through a small file on the card, mounted as the core's drive A,
// which both can read and write. The Pico creates it. Included by both sides.
//
// The loader writes a request; the Pico answers with the same sequence number.
// For a listing it writes the entries first and the reply sector last.
//
// A system's core may need files in the board's flash first: those in the
// server's <System>/flash_layout folder, named for where they go
// (name_0x300000.bin). The Pico answers a launch with the first such file the
// loader has not yet vouched for; the loader compares it with the flash, writes
// it there if the user agrees, asking for the file a piece at a time, and then
// asks for the launch again, counting one more file as seen to.
#ifndef LOADER_PROTO_H
#define LOADER_PROTO_H

#define LP_FILE            "_loader.dat"      // in the card's root
#define LP_FILE_SECTORS    64
#define LP_FILE_MAGIC      "TLMB1"  // starts sector 0; the loader writes only
                                    // to a drive that holds it
#define LP_REQUEST_SECTOR  1
#define LP_REPLY_SECTOR    2
#define LP_ENTRY_SECTOR    3

// request: "TLR1", sequence, type, index (low, high), then
//   byte 8: flash files already seen to (launch), or which one (piece)
//   bytes 10, 11: which piece
// and a path from byte 16
#define LP_REQUEST_MAGIC   "TLR1"
#define LP_LIST            1      // index: entry of the listing on the disk to
                                  // open, or LP_NO_INDEX to list the path
#define LP_LAUNCH          2      // index: entry of the listing to start
#define LP_PIECE           3      // index: that entry; a piece of a flash file
#define LP_NEED_AT         8
#define LP_PIECE_AT        10
#define LP_NO_INDEX        0xffff

// reply: "TLA1", sequence, state, count (low, high), flags,
// the listed folder's path from byte 16, a message from byte 224
#define LP_REPLY_MAGIC     "TLA1"
#define LP_BUSY            1      // working; the message says on what
#define LP_LISTING         2      // the entries are ready
#define LP_FAILED          3      // the message says why
#define LP_LAUNCHING       4      // the game is being fetched and started
#define LP_NEEDS           5      // a file is wanted in the flash: its name is
                                  // the message; address, size and CRC32
                                  // (zlib's) from byte LP_NEEDS_AT
#define LP_PIECE_READY     6      // "count" bytes from sector LP_PIECE_SECTOR
#define LP_NEEDS_AT        288
#define LP_PIECE_SECTOR    43     // 16 sectors, after the entries
#define LP_PIECE_BYTES     8192
// the loader's own settings, which the Pico leaves alone: "TLS1", then
//   byte 4: screen size
//   byte 5: 1 to forget where the user was, otherwise it is remembered
//   from byte 16, 64 bytes: the system last played from
//   from byte 80, 64 bytes: the game
#define LP_SETTINGS_SECTOR 61
#define LP_SETTINGS_MAGIC  "TLS1"
#define LP_SETTINGS_SCREEN 4
#define LP_SETTINGS_FORGET 5
#define LP_SETTINGS_UPDATE 6      // updating the menu in the flash, LP_MODE_...
#define LP_MODE_AUTO       1
#define LP_MODE_ASK        2
#define LP_MODE_OFF        3
// what 0, a setting never chosen, stands for: change this line (and rebuild the
// menu and the software) to make asking the default
#define LP_MODE_UNSET      LP_MODE_AUTO
//   byte 7: which games the lists show: all, those on the card, or the others
#define LP_SETTINGS_FILTER 7
#define LP_SETTINGS_SYSTEM 16
#define LP_SETTINGS_GAME   80
#define LP_SETTINGS_NAME   64

// pages of the loader's settings that the Pico writes (what it knows, and
// things it can do). Request LP_PAGE, index LP_NO_INDEX: byte LP_NEED_AT the
// page, byte LP_ACTION_AT an action to do first, 0 for none. Reply
// LP_PAGE_READY: "count" lines of LP_ENTRY_SIZE bytes from sector
// LP_PIECE_SECTOR (kind, action, 0, 0, text), the page's title as message.
// the status bar: the Pico writes this sector at the loader's start and when
// anything in it changes; the loader looks every couple of seconds. "TLT1",
// byte 4 flags, the address from byte 16, the Wi-Fi network's name from byte 32
#define LP_STATUS_SECTOR   62
#define LP_STATUS_MAGIC    "TLT1"
#define LP_STATUS_NETWORK  1      // connected
#define LP_STATUS_SERVER   2      // the server last answered
#define LP_STATUS_NOSERVER 4      // the server last did not
#define LP_STATUS_UPDATE   5      // byte: an offer about the menu in the flash
#define LP_OFFER_NONE      0
#define LP_OFFER_ASK       1      // ask the user; holding fire says yes
#define LP_OFFER_NOTICE    2      // say that it is about to be written
#define LP_STATUS_ADDRESS  16
#define LP_STATUS_NAME     32
#define LP_ADDRESS_SIZE    16
#define LP_NETWORK_SIZE    33

#define LP_PAGE            4
#define LP_PAGE_READY      7

// The menu in the board's flash. The running menu
// writes "TLI0" to this sector, reads the flash, and then writes "TLI1", its own
// build number at 4, zlib's CRC32 of the first LP_MENU_BYTES of the flash at 8
// and of the first LP_MENU_HEAD of them at 12.
#define LP_IDENT_SECTOR    60
#define LP_IDENT_MAGIC     "TLI1"
#define LP_IDENT_READING   "TLI0"
#define LP_IDENT_BUILD     4
#define LP_IDENT_CRC       8
#define LP_IDENT_HEAD      12
#define LP_MENU_BYTES      907418u    // a menu bitstream, exactly
#define LP_MENU_HEAD       4096u
// request LP_UPDATE, index LP_NO_INDEX, byte LP_ACTION_AT: the menu's side of
// an offer. It gets no reply.
#define LP_UPDATE          5
#define LP_UPDATE_SHOWN    1      // the notice is on the screen
#define LP_UPDATE_YES      2      // the user held fire on the question
#define LP_UPDATE_NO       3
// in a page request: the menu board's flash, 3 bytes of maker and size, then
// its 8 byte factory number
#define LP_BOARD_AT        400
#define LP_BOARD_BYTES     11
// and the bytes of its program memory the menu has spare, low byte first (4);
// 0 from a menu that does not say
#define LP_SPARE_AT        412
#define LP_ACTION_AT       9
#define LP_PAGE_BOARD      1
#define LP_PAGE_BLUETOOTH  2
#define LP_PAGE_LOG        3
#define LP_PAGE_FIRMWARE   4
#define LP_PAGE_RELOAD     5      // load the menu afresh
#define LP_PAGE_ABOUT      6
#define LP_LINE_TEXT       0
#define LP_LINE_ACTION     1      // done by pressing fire
#define LP_LINE_HOLD       2      // done by holding fire for two seconds
#define LP_LINE_ENTRY      4      // what is being typed: the menu's on-screen
                                  // keyboard works on it, sending the Pico's
                                  // LP_KEY_... actions
#define LP_KEY_ERASE       14
#define LP_KEY_CHARACTER   128    // + (character - 32)
#define LP_LINE_LIVE       3      // from the Pico's page code, not sent as a
                                  // line: the page changes by itself
#define LP_FLAG_LIVE       2      // in a page reply: ask for it again shortly
#define LP_PAGE_LINES      48
#define LP_LINE_WIDTH      46     // longer text is wrapped by the Pico
// where flash files may go: whole 64 KB blocks above the first megabyte
// (the core the board starts with) of the 8 MB chip
#define LP_FLASH_FIRST     0x100000u
#define LP_FLASH_END       0x800000u
#define LP_FLASH_BLOCK     0x10000u
#define LP_FLASH_LARGEST   0x400000u
#define LP_FLAG_OFFLINE    1      // the server could not be reached

#define LP_PATH_AT         16
#define LP_PATH_SIZE       200    // as "Atari ST/disk", "" for the systems
#define LP_MESSAGE_AT      224
#define LP_MESSAGE_SIZE    64

// entry: flags, 0, games on the card (low, high; folders), name from byte 4
#define LP_ENTRY_SIZE      128
#define LP_NAME_SIZE       124
#define LP_DIR             1
#define LP_ON_CARD         2
#define LP_ON_SERVER       4
#define LP_MAX_ENTRIES     160    // 40 sectors

#endif
