#ifndef SDC_H
#define SDC_H

#include <stdbool.h>
#include <stdint.h>
#include "config.h"
#include <ff.h>

// fatfs mounts the card under /sd
#define CARD_MOUNTPOINT "/sd"

typedef struct sdc_dir {
  char *name;
  unsigned long len;
  int is_dir;
  struct sdc_dir *next;
} sdc_dir_entry_t;

int sdc_init(void);
// the end of a core session; sdc_init() starts the next
void sdc_session_close(void);
int sdc_image_open(int drive, char *name);
sdc_dir_entry_t *sdc_readdir(int drive, char *name, const char *exts);
int sdc_handle_event(void);
void sdc_lock(void);
void sdc_unlock(void);
// the lock if nobody holds it, without waiting
bool sdc_try_lock(void);
// one sector as it is on the card; the lock is the caller's. 0 if it arrived
int sdc_read_sector(unsigned long sector, unsigned char *buffer);
// lone sectors that read differently twice, and that did not read back
extern unsigned sdc_read_differed, sdc_write_differed;
// card writes refused until allowed; a line on what last went wrong
extern bool sdc_writes_held;
extern unsigned sdc_writes_refused;
void sdc_trouble_report(char *line, int size);
#ifdef MCU_HW_SPI_BULK
void sdc_run_test(unsigned long first, unsigned sectors, char *said, int size);
#endif
extern bool (*sdc_data_hook)(uint8_t *into);
int sdc_read_slowly(unsigned long sector, unsigned char *buffer);   // the lock held
extern bool sdc_check_lone;
// how often the lock has been given back
unsigned sdc_unlocks(void);
char *sdc_get_image_name(int drive);
char *sdc_get_cwd(int drive);
void sdc_set_cwd(int drive, char *path);
void sdc_set_default(int drive, const char *name);
// drops what the settings remember for a drive, before the defaults are mounted
void sdc_forget_default(int drive);
void sdc_mount_defaults(void);
bool sdc_image_upload_in_progress(void);
bool sdc_check_for_pending_image_uploads(void);

// Stage A4 (2026-11-24, design notes): whether
// drive's currently-open image engaged the companion protocol's
// DIRECT mode (single contiguous fragment, core reads the SD card
// itself with no Pico relay) or not, and its fragment count/size -
// set only by sdc_image_open(), nothing else. Returns false (leaving
// the out params untouched) if drive is out of range or has never
// been opened.
bool sdc_get_direct_status(int drive, bool *direct, uint32_t *fragments, uint32_t *size);

// Writes a few lines of plain text to local_path summarising every
// drive's sdc_get_direct_status() - the self-verifying record this
// project has used all night in place of a live debug channel this
// hardware doesn't have: readable afterwards without anyone having
// watched the screen at the right moment. Call once per boot, after
// the real mounts are done, before the core leaves reset.
void sdc_write_direct_status_file(const char *local_path);

// sector writes the core reported as failed, and writes a retry put right
extern unsigned sdc_write_failures, sdc_write_recovered;

// where the time of the Pico's own sector reads and writes has gone since the start
typedef struct {
  uint32_t sectors;
  uint64_t free_us;     // waiting until the card is free of the core
  uint64_t card_us;     // waiting for the card (a read: for the sector to be there)
  uint64_t move_us;     // the 512 bytes between Pico and FPGA
} sdc_times_t;
extern sdc_times_t sdc_read_times, sdc_write_times;

// a trial of faster settings for a sector's data bytes (mcu_hw.h)
typedef struct { unsigned sectors, different, failed, test_us, plain_us; } sdc_spi_result_t;
void sdc_spi_test(unsigned hz, unsigned gap, unsigned sectors, bool writing,
                  sdc_spi_result_t *r);
int sdc_fs_type(void);
// one sector of the image mounted in a drive, bypassing the file system
bool sdc_image_sector(int drive, uint32_t sector, uint8_t *buffer, bool write);

#endif // SDC_H
