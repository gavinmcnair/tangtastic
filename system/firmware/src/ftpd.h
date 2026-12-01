/*
 * ftpd — minimal FTP server
 */
#ifndef _FTPD_H
#define _FTPD_H

void ftpd_init(void);

// the last file sent to a client: where its time went
#include "sdc.h"
typedef struct {
  uint32_t bytes;
  uint64_t total_us, card_us, net_us;   // card: reading the file; net: sending it
  sdc_times_t sectors;                  // the sector reads made meanwhile
} ftpd_sent_t;
extern ftpd_sent_t ftpd_last_sent;

#endif
