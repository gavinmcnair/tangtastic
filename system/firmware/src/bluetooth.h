#ifndef _BLUETOOTH_H
#define _BLUETOOTH_H

#include "loader_service.h"   // ls_line_t

void bluetooth_init(void);  // set up, with the radio still off; returns
void bluetooth_run(void);   // runs the btstack loop, never returns
// switches the radio on, and calls the paired devices for a short while so that
// they come back
void bluetooth_call_paired(void);
// the loader's Bluetooth page: does what "action" asks (0: nothing), then
// writes the page. All of pairing and connecting is here and in the loader.
void bluetooth_page(ls_line_t line, void *context, uint8_t action);

// switches the radio off, waiting until it is: before a core load that it
// would disturb. bluetooth_start() (or a restart) brings paired devices back.
void bluetooth_stop(void);
void bluetooth_start(void);
// the end of a core session: connections stay, what was pressed is forgotten
void bluetooth_session_reset(void);

#endif // _BLUETOOTH_H
