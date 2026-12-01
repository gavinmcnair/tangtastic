/*
  main.c - MiSTeryNano FPGA Companion Pi Pico variant

*/

#include <stdio.h>
#include <string.h>
#include "../mcu_hw.h"

#include "../config.h"
#include "../sysctrl.h"
#include "../sdc.h"
#include "../osd.h"
#include "../menu.h"
#include "../loader_proto.h"
#include "../inifile.h"
#include "../gowin.h"
#include "../debug.h"
#include "../ftpd.h"
#include "../telnetd.h"
#include "../xml.h"
#include "../at_wifi.h"
#include "../ps2helper.h"
#include "../cpc_autotype.h"
#include "../session.h"

// Amstrad CPC: types the command named in a disk's file name (cpc_autotype.h).
// In a task of its own, so the core's sector requests are served meanwhile.
static void cpc_autotype_key(uint8_t usage, uint8_t modifier, bool down) {
  if(sw_pending()) return;      // the rest is for a core that is going
  if(down) kbd_tx_hid_ps2_make(usage, modifier);
  else     kbd_tx_hid_ps2_break(usage, modifier);
}

static void cpc_autotype_wait(int ms) {
  if(sw_pending()) return;
  vTaskDelay(pdMS_TO_TICKS(ms));
}

static void cpc_autotype_task(void *command) {
  // the core copies its ROMs from flash and then ignores keys for 2 s, and
  // BASIC has to be at its prompt
  unsigned started_in = sw_generation();
  vTaskDelay(pdMS_TO_TICKS(4000));
  // typed only while the core it was meant for is still the one running
  while(!sw_enter()) {
    if(sw_generation() != started_in) vTaskDelete(NULL);
    vTaskDelay(pdMS_TO_TICKS(100));
  }
  if(sw_generation() == started_in)
    cpc_type((const char*)command, cpc_autotype_key, cpc_autotype_wait);
  sw_leave();
  vTaskDelete(NULL);
}

/*-----------------------------------------------------------*/
/*---            main FPGA communication task            ----*/
/*-----------------------------------------------------------*/

// the session task (core_switch.h)
TaskHandle_t com_task_handle = NULL;

// Starts a session with the core that is in the FPGA now: its menu, settings and
// drives. Run once after a start, and again after each change of core.
bool core_session_start(void) {
  // startup FPGA, this will also put the core into reset
  if(!sys_wait4fpga()) return false;
  // FPGA is ready and can be talked to
#ifdef ENABLE_CORE_SWITCH
  mcu_hw_guard_feed();
#endif

  // initialitze SD card
  sdc_init();

  // try to load the global config: once, or again if there was no card yet
  static bool settings_read = false;
  if(!settings_read) {
    inifile_config_read();
    settings_read = sdc_fs_type() != 0;
#ifdef ENABLE_CORE_STORE
    menu_server_load();
#endif
  }
#ifdef ENABLE_CORE_SWITCH
  session_read_setting();
  mcu_hw_guard_feed();
#endif
  
  // try to load a config .xml from sd card. If the core has identified itself,
  // then e.g. atarist.xml will be read. otherwise config.xml
  // (in later sessions the file server is running and shares the card)
  static FIL fil;
  sdc_lock();
  bool on_card = f_open(&fil, sys_get_config_name(), FA_OPEN_EXISTING | FA_READ) == FR_OK;
  if(!on_card) sdc_unlock();
  if(on_card) {
    config_init();

    UINT br; char c;
    debugf("Loading XML config from file");

    // read byte by byte. Slow but that doesn't hurt ...
    FRESULT r = f_read(&fil, &c, 1, &br);
    while(r == FR_OK && br) {
	xml_parse(c);      
	r = f_read(&fil, &c, 1, &br);
    }    
    f_close(&fil);
    sdc_unlock();

    config_dump();
  } else {
    // no XML on SD card, try to load from core itself
    char *cfg_str = sys_get_config();
    if(cfg_str) {
	debugf("Loading XML config from core");
	config_init();
	char *c = cfg_str;
	while(*c) xml_parse(*c++); 
	config_dump();
	vPortFree(cfg_str);
    } else
	debugf("No valid config found, neither on sd card nor in core");
  }

  // process any pending interrupt. Filter out irq 1 which is the
  // FPGA cold boot event which we ignore since we just booted outselves
  sys_handle_interrupts(sys_irq_ctrl(0xff), true);
  
  // by default, DB9 interrupts are disabled. Reading
  // the DB9 state enables them. This is what hid_handle_event
  // does.
  hid_handle_event();

  // initialize on-screen-display and menu system
  osd_init();    
  menu_init();
#ifdef ENABLE_CORE_SWITCH
  mcu_hw_guard_feed();
#endif

#ifdef ENABLE_CORE_STORE
  // A core staged just before a restart is loaded now, before the files left
  // for its drives are read below. The load ends in another restart. (Left
  // armed only where a restart is part of a change of core.)
  if(menu_staged_load())
    for(;;) vTaskDelay(pdMS_TO_TICKS(1000));
#endif

  // before any disk is mounted, so the launcher cannot see old state
  if(menu_loader_core())
    menu_loader_prepare();

  // Images the launcher or a menu button left for this start-up, one file
  // per slot (menu.c, menu_write_pending): mcu_hw_upload_core_http() ends by
  // rebooting the Pico, so the choice has to survive on the card and is
  // applied here, after sdc_mount_defaults(), so it wins over the settings.
  //
  // All card writing is done before the first image is mounted: a core may
  // start reading the moment it is, and a write at that time has been seen
  // to fail (SNES, 2026-11-25).
  //
  // The SNES core is given its cartridge only after it has started, the way
  // choosing it in the overlay does: mounted during start-up the screen
  // stayed black, chosen again afterwards the game ran (board, 2026-11-25).
  // The Spectrum core types LOAD "" when a tape arrives, which it can only
  // act on once the machine is out of reset and has started.
  int late_ms = 0;
  if(cfg && cfg->name) {
    if(!strcmp(cfg->name, "SNES")) late_ms = 2000;
    if(!strcmp(cfg->name, "ZXSpectrum")) late_ms = 3000;
  }
  bool late_cartridge = late_ms != 0;
  bool pending_applied = false;
  // 196: "library/<system>_<flattened payload>" must not be cut short
  static char pending[8][300];
  memset(pending, 0, sizeof(pending));      // nothing from the last session
  // They are read first: a drive that has one must not be given the image the
  // settings remember, or the core starts reading that one and then has the
  // chosen one swapped in under it.
  {
    for(int slot = 0; slot < 8; slot++) {
      char path[32];
      FIL f;
      snprintf(path, sizeof(path), "/sd/_pending_drive%d.txt", slot);
      sdc_lock();
      FRESULT r = f_open(&f, path, FA_OPEN_EXISTING | FA_READ);
      if(r == FR_OK) {
        UINT br = 0;
        f_read(&f, pending[slot], sizeof(pending[slot]) - 1, &br);
        f_close(&f);
        pending[slot][br] = 0;
        pending[slot][strcspn(pending[slot], "\r\n")] = 0;
      }
      sdc_unlock();
      if(r == FR_OK)
        menu_discard_pending(path);   // each applies once
    }

    for(int slot = 0; slot < 8; slot++)
      if(pending[slot][0])
        sdc_forget_default(slot);
  }

  // open disk images, either defaults set in sdc_init or
  // user configure ones from the ini file. This will also
  // start rom image transfers if specified in the ini file
  sdc_mount_defaults();

  {
    // The Sega core's save file (slot 1) goes in after its cartridge, which
    // may be in slot 2. Every other core takes its slots in order.
    static const uint8_t save_last[8] = {0, 2, 3, 4, 5, 6, 7, 1};
    bool sega = cfg && cfg->name && !strcmp(cfg->name, "SMS");
    for(int i = 0; i < 8; i++) {
      int slot = sega ? save_last[i] : i;
      if(!pending[slot][0]) continue;
      pending_applied = true;
      if(!strcmp(pending[slot], "-")) {   // "start with this drive empty"
        sdc_image_open(slot, NULL);
        pending[slot][0] = 0;
        continue;
      }
      if(late_cartridge && slot == 0) continue;   // after "ready", below
      debugf("main: mounting '%s' in slot %d", pending[slot], slot);
      sdc_set_cwd(slot, "/sd");
      sdc_image_open(slot, pending[slot]);  // does its own locking
    }

  }

  // the loader talks through its own file in drive A, whatever the settings say
  if(menu_loader_core()) {
    sdc_set_cwd(0, "/sd");
    sdc_image_open(0, LP_FILE);
  }

  // Stage A4 (2026-11-24): a self-verifying, on-disk record of
  // whether each mounted drive engaged the companion protocol's
  // DIRECT mode - this hardware has no UART/serial debug channel,
  // so this is the only way to check it after the fact without
  // having watched a dialog at the right moment.
  // (not after a launch: the core is then busy reading its game)
  if(!pending_applied)
    sdc_write_direct_status_file("/sd/_direct_status.txt");

  // Amstrad CPC: a disk's file name may ask for a model ("[464]"). Set after
  // cpc.ini has been read and while the core is still held in reset.
  if(cfg && cfg->name && !strcmp(cfg->name, "CPCTang") && pending_applied) {
    int model = cpc_model_from_name(pending[0]);
    if(model >= 0) menu_set_value('Y', model);
  }

#ifdef ENABLE_CORE_SWITCH
  mcu_hw_guard_feed();
#endif

  // finally run the ready action. This will usually get the core out of reset
  // On setups not using core configs, just release FPGA from reset
  // But this should actually never be the case nowadays.
  // TODO: An image upload may still be in progress ...
  if(!sdc_image_upload_in_progress()) {
    if(!cfg) sys_set_val('R', 0);
    else     sys_run_action_by_name("ready");
  } else
    debugf("Image upload in progress, delaying ready action");

  if(late_cartridge && pending[0][0]) {
    vTaskDelay(pdMS_TO_TICKS(late_ms)); // let the core come up
    debugf("main: inserting cartridge '%s'", pending[0]);
    sdc_set_cwd(0, "/sd");
    sdc_image_open(0, pending[0]);
  }

  if(cfg && cfg->name && !strcmp(cfg->name, "CPCTang") && pending_applied) {
    static char command[24];
    if(cpc_command_from_name(pending[0], command, sizeof(command)))
      xTaskCreate(cpc_autotype_task, "autotype", 1024, command,
                  CONFIG_MAX_PRIORITY-10, NULL);
  }

  static bool services_started = false;
  if(!services_started) {
    services_started = true;
#ifndef NO_NETWORK_SERVICES
    ftpd_init();
#endif
  
    // finally prepare for wifi communication
    at_wifi_init();
  }
  return true;
}

// serves the running core, and carries out changes of core
static void serve_core(void) {
  debugf("Entering main loop");

  for(;;) {
    mcu_hw_irq_ack();  // (re-)enable interrupt
#ifdef ENABLE_CORE_SWITCH
    uint32_t woken = ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(1000));
    if(sw_pending()) {
      sw_run();
      continue;
    }
    if(!woken) continue;
#else
    ulTaskNotifyTake( pdTRUE, portMAX_DELAY);
#endif
    sys_handle_interrupts(sys_irq_ctrl(0xff), false);
  }
}

static void com_task(__attribute__((unused)) void *p ) {
  debugf("Starting main communication task");
  
  if(core_session_start()) {
#ifdef ENABLE_CORE_SWITCH
    sw_opened();
#endif
    serve_core();
  }

  /* This will only be reached if the FPGA is not ready */
  /* So loop foreever while e.g. USB is still being handled */
  /* e.g. for debugging */
#ifdef USE_USB_JTAG
  int no_fpga_polls = 0;
#endif
  for(;;) {
#ifdef USE_USB_JTAG
#ifdef ENABLE_CORE_SWITCH
    // Still nothing 8 s after that: the flash holds no menu that starts (a
    // write of it cut short, perhaps). The staged copy of the card's menu is
    // loaded; it can then put the flash right.
    if(no_fpga_polls == 64 && !sys_status_is_valid()) {
      debugf("Still no FPGA core: loading the staged menu");
      mcu_hw_recover_menu();
    }
#endif
    // E.g. after a failed core load: after about 8 s without
    // a core, let Wi-Fi start (it waits for config.ini on the card, which
    // is unreachable without a core) and reload the FPGA from flash once.
    if(++no_fpga_polls == 32) {
      debugf("No FPGA core: starting network, reloading FPGA from flash");
      inifile_config_skip();
      gowin_fpga_recover();
    }
#endif
    // frequently check for an FPGA to show up and reboot to
    // startup normally if one is detected
    if(sys_status_is_valid()) {
      debugf("FPGA detected!");
      // This may be due to a USB download. So give USB
      // some time to finish. The same happens in sysconfig.c
      vTaskDelay(pdMS_TO_TICKS(2000));
#ifdef ENABLE_CORE_SWITCH
      if(!sw_legacy() && core_session_start()) {
        sw_opened();
        serve_core();
      }
#endif
      mcu_hw_reset();
    }
      
    vTaskDelay(pdMS_TO_TICKS(250));
  }
}

#ifdef ESP_PLATFORM
void app_main( void )
#else
int main( void )
#endif
{
  mcu_hw_init();
#ifndef NO_NETWORK_SERVICES
  telnetd_init();
#endif
#ifdef ENABLE_CORE_SWITCH
  session_init();
#endif
  
  // run FPGA com thread
  // the stack also carries a core load, with its 4 KB buffer. Words; 5 KB was
  // the most used on the board (1 Dec), 32 KB was kept
  xTaskCreate( com_task, "FPGA Com", 4096, NULL, CONFIG_MAX_PRIORITY-1, &com_task_handle );

  mcu_hw_main_loop();

#ifndef ESP_PLATFORM
  return 0;
#endif
}
/*-----------------------------------------------------------*/

