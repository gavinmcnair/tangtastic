/*
  menu.c - MiSTeryNano menu based in u8g2

  This version includes the old static MiSTeryNano type of menu
  as well as the new config driven one.

*/
  
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdbool.h>
#include <ff.h>
#include <diskio.h>

#ifdef ESP_PLATFORM
#include <freertos/FreeRTOS.h>
#include <freertos/timers.h>
#include <freertos/task.h>
#include <freertos/queue.h>
#else
#include <FreeRTOS.h>
#include <timers.h>
#include <task.h>
#include <queue.h>
#include <semphr.h>
#endif

#include "card_copy.h"
#ifdef MENU_MUSIC
#include "music_table.h"
#include "music_sync.h"
#include "music_pace.h"
#include "loader_proto.h"
#endif
#include "sdc.h"
#include "osd.h"
#include "inifile.h"
#include "menu.h"
#include "loader_service.h"
#include "loader_proto.h"
#include "server_setup.h"
#include "sysctrl.h"
#include "debug.h"
#include "mcu_hw.h"
#include "gowin.h"
#include "session.h"
#ifdef USE_USB_JTAG
#include "ftdi_host.h"
#endif

#ifdef ENABLE_BLUETOOTH
#include "bluetooth.h"
#endif

// declared here as the menu code above their definitions uses them
#if defined(PICO_RP2040) || defined(PICO_RP2350)
#define HTTP_CORE_MENU_AVAILABLE
static void http_core_refresh_catalog(void);
static void menu_bench_load(void);
static void menu_change_to(const char *url);
static config_menu_t http_core_submenu; // tentative decl; initialized definition is further down
// the loader core's task, defined further down
static void loader_task(void *params);
#ifdef MENU_MUSIC
static SemaphoreHandle_t music_lock;    // around the menu music's table
#endif
#endif

// this is the u8g2_font_helvR08_te with any trailing
// spaces removed
#include "font_helvR08_te.c"

// some constants for arrangement
// The OSD (currently) is 64 pixel high. To allow for a proper
// box around a text line, it needs to be 12 pixels high. A total
// of five lines is 5*12 = 60 + title seperation line
#define MENU_LINE_Y      13   // y pos of seperator line
#define MENU_ENTRY_H     12   // height of regular menu entries
#define MENU_ENTRY_BASE   9   // font baseline offset


#define MENU_FORM_FSEL           -1

#define MENU_ENTRY_INDEX_ID       0
#define MENU_ENTRY_INDEX_LABEL    1
#define MENU_ENTRY_INDEX_FORM     2
#define MENU_ENTRY_INDEX_OPTIONS  2
#define MENU_ENTRY_INDEX_VARIABLE 3

// menu types
#define MENU_TYPE_MENU          0
#define MENU_TYPE_FILESELECTOR  1
#define MENU_TYPE_CUSTOM        2  // only internally used

typedef struct config_custom_S {
  char *label;

  // Pointer to function the returns the number of active entries in
  // this custom dialog. This is the number of "lines" that can be
  // selected with the up and down keys
  int (*length)(void); 
  
  // Pointer to function that draws the custom contents
  void (*draw)(void); 
  
} config_custom_t;

/* new menu state */
typedef struct menu_state {
  int type;
  int selected; 
  int scroll;
  union {
    const config_menu_t *menu;  
    const char *label;             // used for file/image selector, only
    const config_custom_t *custom;  
  };
  
  // file selector related
  sdc_dir_entry_t *dir;

  struct menu_state *prev;
} menu_state_t;

typedef struct {
  char index;
  char **ext;
  config_action_t *action;  // action to be run afterwards

  // string and icon to be used if nothing is selected
  // by default this is "[X] No Disk"
  char *none_str;
  unsigned char *none_icn;
} fsel_state_t;

// menu state is a stack since as the menu is hierarchical
static menu_state_t *menu_state = NULL;
static fsel_state_t fsel_state;

#ifdef ENABLE_CORE_STORE
// one task at a time stages a core, see menu_load_from_card()
static SemaphoreHandle_t menu_stage_lock;
#endif

/* =========== handling of variables ============= */
static menu_variable_t *variables = NULL;

menu_variable_t *menu_get_variables(void) {
  return variables;
}

static int menu_variable_get(char id) {
  menu_variable_t *v = variables;

  while(v) {
    if(v->id == id) return v->value;
    v = v->next;
  }
  return 0;  
}

static bool menu_variable_exists(char id) {
  menu_variable_t *v = variables;

  while(v) {
    if(v->id == id) return true;
    v = v->next;
  }
  return false;  
}

static void menu_variable_set(char id, int value) {
  menu_variable_t *v = variables;
  
  while(v) {
    if(v->id == id) {
      if(v->value != value) {
	v->value = value;
	// also set this in the core
	sys_set_val(id, value);
      }
    }
    v = v->next;
  }
}

static void menu_setup_variable(char id, int value) {
  // menu_debugf("setup variable '%c' = %d", id, value);

  // allocate new entry
  menu_variable_t *variable = pvPortMalloc(sizeof(menu_variable_t));
  variable->id = id;
  variable->value = value;
  variable->next = NULL;

  if(!variables)
    variables = variable;
  else {
    menu_variable_t *v = variables;
    while(v->next) v = v->next;
    v->next = variable;
  }

  // also set the value in the core
  sys_set_val(id, value);
}

static void menu_setup_menu_variables(const config_menu_t *menu) {
  config_menu_entry_t *me = menu->entries;
  while(me) {
    if(me->type == CONFIG_MENU_ENTRY_MENU)
      menu_setup_menu_variables(me->menu);
    
    if(me->type == CONFIG_MENU_ENTRY_LIST) {
      // setup variable ...
      menu_setup_variable(me->list->id, me->list->def);
    }
    
    if(me->type == CONFIG_MENU_ENTRY_TOGGLE) {
      // setup variable ...
      menu_setup_variable(me->toggle->id, me->toggle->def);
    }
    
    if(me->type == CONFIG_MENU_ENTRY_RANGE) {
      // setup variable ...
      menu_setup_variable(me->range->id, me->range->def);
    }
    
    me = me->next;
  }
}

static void menu_setup_variables(void) {
  // variables occur in two places:
  // in the set command used in actions
  // in menu items (currently only in lists as buttons use actions)

  // Only the variables from menu items are actually stored permanently.
  // Action variables are sent into the core and processed there.
  
  // search through menu tree for lists
  menu_setup_menu_variables(cfg->menu);  
}


void menu_set_value(unsigned char id, int8_t value) {
  // this is called when reading the ini file
  // We allow values in the ini file which are actually not in the
  // menu at all. This can be used for "static" changes which are made
  // once by manually manipulating the ini file e.g. with a text
  // editor

  if(!menu_variable_exists(id)) {
    // previous companion versions were writing the action related variables
    // into the ini file as well. This mainly affected the 'R' variable often
    // used for reset. We ignore this particular variable by now as this was
    // not intentinal. This should be removed one day.
    if(id == 'R') {
      menu_debugf("suppressing 'R' reset variable");
      return;
    }
    menu_setup_variable(id, value);
  } else
    menu_variable_set(id, value);
}

// various 8x8 icons
static const unsigned char icn_right_bits[]  = { 0x00,0x04,0x0c,0x1c,0x3c,0x1c,0x0c,0x04 };
static const unsigned char icn_left_bits[]   = { 0x00,0x20,0x30,0x38,0x3c,0x38,0x30,0x20 };
static const unsigned char icn_floppy_bits[] = { 0xff,0x81,0x83,0x81,0xbd,0xad,0x6d,0x3f };
static const unsigned char icn_empty_bits[] =  { 0xc3,0xe7,0x7e,0x3c,0x3c,0x7e,0xe7,0xc3 };
static const unsigned char icn_on_bits[] =     { 0x3c,0x42,0x99,0xbd,0xbd,0x99,0x42,0x3c };
static const unsigned char icn_off_bits[] =    { 0x3c,0x42,0x81,0x81,0x81,0x81,0x42,0x3c };

void u8g2_DrawStrT(u8g2_t *u8g2, u8g2_uint_t x, u8g2_uint_t y, const char *s) {
  // get length of string
  int n = 0;
  while(s[n] && s[n] != ';' && s[n] != ',' && s[n] != '|') n++;

  // create a 0 terminated copy in the stack
  char buffer[n+1];
  strncpy(buffer, s, n);
  buffer[n] = '\0';
  
  u8g2_DrawStr(u8g2, x, y, buffer);
}

#define FS_ICON_WIDTH 10
static int fs_scroll_cur = -1;

static int dir_len(sdc_dir_entry_t *d) {
  int len = 0;
  while(d) {
    d = d->next;
    len++;
  }
  return len;
}

static sdc_dir_entry_t *dir_entry(sdc_dir_entry_t *d, int n) {
  while(n && d) {
    d = d->next;
    n--;
  }
  return d;
}

static void menu_fs_scroll_entry(void) {
  // no scrolling
  if(fs_scroll_cur < 0) return;
  
  // don't scroll anything else
  if(menu_state->type != MENU_TYPE_FILESELECTOR) return;
  
  int row = menu_state->selected - 1;
  int y =  MENU_LINE_Y + MENU_ENTRY_H * (row-menu_state->scroll+1);
  int width = u8g2_GetDisplayWidth(&u8g2);

  // jump to the row'th entry in the dir listing
  int swid = u8g2_GetStrWidth(&u8g2, dir_entry(menu_state->dir, row)->name) + 1;

  // fill the area where the scrolling entry would show
  u8g2_SetClipWindow(&u8g2, FS_ICON_WIDTH, y-MENU_ENTRY_BASE, width, y+MENU_ENTRY_H-MENU_ENTRY_BASE);  
  u8g2_DrawBox(&u8g2, FS_ICON_WIDTH, y-MENU_ENTRY_BASE, width-FS_ICON_WIDTH, MENU_ENTRY_H);
  u8g2_SetDrawColor(&u8g2, 0);

  int scroll = fs_scroll_cur++ - 25;   // 25 means 1 sec delay
  if(fs_scroll_cur > swid-width+FS_ICON_WIDTH+50) fs_scroll_cur = 0;
  if(scroll < 0) scroll = 0;
  if(scroll > swid-width+FS_ICON_WIDTH) scroll = swid-width+FS_ICON_WIDTH;
  
  u8g2_DrawStr(&u8g2, FS_ICON_WIDTH-scroll, y, dir_entry(menu_state->dir, row)->name);
  
  // restore previous draw mode
  u8g2_SetDrawColor(&u8g2, 1);
  u8g2_SetMaxClipWindow(&u8g2);
  u8g2_SendBuffer(&u8g2);
}

void menu_timer_enable(bool on);

static void menu_fs_draw_entry(int row, sdc_dir_entry_t *entry) {      
  static const unsigned char folder_icon[] = { 0x70,0x8e,0xff,0x81,0x81,0x81,0x81,0x7e };
  static const unsigned char up_icon[] =     { 0x04,0x0e,0x1f,0x0e,0xfe,0xfe,0xfe,0x00 };
  static const unsigned char empty_icon[] =  { 0xc3,0xe7,0x7e,0x3c,0x3c,0x7e,0xe7,0xc3 };

  int y =  MENU_LINE_Y + MENU_ENTRY_H * (row+1);
  int width = u8g2_GetDisplayWidth(&u8g2);
  
  if(entry->name[0] == '/') {
    if(fsel_state.none_str) u8g2_DrawStr(&u8g2, FS_ICON_WIDTH, y, fsel_state.none_str);
    else                    u8g2_DrawStr(&u8g2, FS_ICON_WIDTH, y, "No Disk");
  } else {
    char str[strlen(entry->name)+1];
    strcpy(str, entry->name);
  
    // properly ellipsize string
    int dotlen = u8g2_GetStrWidth(&u8g2, "...");
    if(u8g2_GetStrWidth(&u8g2, str) > width-FS_ICON_WIDTH) {
      // the entry is too long to fit the menu.    
      // check if this is the selected file and then enable scrolling
      if(row == menu_state->selected - menu_state->scroll - 1)
	fs_scroll_cur = 0;
      
      // enable timer, to allow animations
      menu_timer_enable(true);
      
      while(u8g2_GetStrWidth(&u8g2, str) > width-FS_ICON_WIDTH-dotlen) str[strlen(str)-1] = 0;
      if(strlen(str) < sizeof(str)-4) strcat(str, "...");
    }
  
    u8g2_DrawStr(&u8g2, FS_ICON_WIDTH, y, str);
  }
  
  // draw folder icon in front of directories
  if(entry->is_dir)
    u8g2_DrawXBM(&u8g2, 1, y-8, 8, 8,
		 (entry->name[0] == '/')?(fsel_state.none_icn?fsel_state.none_icn:empty_icon):
		 strcmp(entry->name, "..")?folder_icon:
		 up_icon);

  if(menu_state->selected == row+menu_state->scroll+1)
    u8g2_DrawButtonFrame(&u8g2, 0, y, U8G2_BTN_INV, width, 1, 1);
}

static void menu_push(void) {
  menu_debugf("menu_push()");

  // allocate a new menu entry
  menu_state_t *state = pvPortMalloc(sizeof(menu_state_t));

  // insert the new entry at begin of chain
  state->prev = menu_state;
  menu_state = state;
}

static int menu_len(const config_menu_t *menu) {
  int entries = 0;
  config_menu_entry_t *me = menu->entries;
  while(me) {
    entries++;
    me = me->next;
  }
  return entries;
}

static int menu_count_entries(void) {
  int entries = 0;

  if(menu_state->type == MENU_TYPE_MENU)
    entries = menu_len(menu_state->menu);
  else if(menu_state->type == MENU_TYPE_FILESELECTOR)
    entries = dir_len(menu_state->dir);
  else if(menu_state->type == MENU_TYPE_CUSTOM)
    if(menu_state->custom->length)
      entries = menu_state->custom->length();
    
  return entries+1;  // title is also an entry
}

static bool menu_is_root(const config_menu_t *menu) {
  return menu == cfg->menu;
}

static int menu_entry_is_usable(void) {
  // not root menu? Then all entries are usable. Root menu
  // title is only usable if no hid keyboard or gamepad is present
  if(!menu_is_root(menu_state->menu) || !mcu_hw_hid_present()) return 1;

  // in root menu only the title is unusable
  return menu_state->selected != 0;
}

static config_menu_entry_t *menu_get_selected_entry(void) {
  // first check if there's a menu at all  
  if(menu_state->type != MENU_TYPE_MENU)
    return NULL;
  
  config_menu_entry_t *entry = menu_state->menu->entries;
  for(int i=0;i<menu_state->selected - 1;i++) entry=entry->next;
  return entry;
}
  
static void menu_entry_go(int step) {

  // the up/down events change the a range value in edit mode
  config_menu_entry_t *entry = menu_get_selected_entry();
  if(entry && entry->type == CONFIG_MENU_ENTRY_RANGE && entry->range->edit) {
    int value = menu_variable_get(entry->range->id);

    value -= step;
    if(value > entry->range->max) value = entry->range->max;
    if(value < entry->range->min) value = entry->range->min;          

    menu_variable_set(entry->range->id, value);
    return;
  }							  
  
  int entries = menu_count_entries();
  do {
    menu_state->selected += step;
    
    // single step wraps top/bottom, paging does not
    if(abs(step) == 1) {    
      if(menu_state->selected < 0) menu_state->selected = entries + menu_state->selected;
      if(menu_state->selected >= entries) menu_state->selected = menu_state->selected - entries;
    } else {
      // limit to top/bottom. Afterwards step 1 in opposite
      // direction to skip unusable entries
      if(menu_state->selected < 1) { menu_state->selected = 1; step = 1; }	
      if(menu_state->selected >= entries) { menu_state->selected = entries - 1; step = -1; }
    }

    // scrolling needed?
    if(step > 0) {
      if(entries <= 5)                            menu_state->scroll = 0;
      else {
	if(menu_state->selected <= 3)             menu_state->scroll = 0;
	else if(menu_state->selected < entries-2) menu_state->scroll = menu_state->selected - 3;
	else                                      menu_state->scroll = entries-5;
      }
    }

    if(step < 0) {
      if(entries <= 5)                            menu_state->scroll = 0;
      else {
	if(menu_state->selected <= 2)             menu_state->scroll = 0;
	else if(menu_state->selected < entries-3) menu_state->scroll = menu_state->selected - 2;
	else                                      menu_state->scroll = entries-5;
      }
    }    
  } while(!menu_entry_is_usable());
}

static void menu_draw_title(const char *s, bool arrow, bool selected) {
  int x = 1;

  // draw left arrow for submenus
  if(arrow) {
    u8g2_DrawXBM(&u8g2, 0, 1, 8, 8, icn_left_bits);    
    x = 8;
  } else if(!mcu_hw_hid_present()) {
    // without keyboard or joystick connected, the menu runs in
    // "single button" mode
  
    // no arrow? Then this is the root menu. In that case
    // a cross is drawn in "single button mode"
    u8g2_DrawXBM(&u8g2, 0, 1, 8, 8, icn_empty_bits);    
    x = 10;
  }
  
  // draw title in bold and seperator line
  u8g2_SetFont(&u8g2, u8g2_font_helvB08_tr);
  u8g2_DrawStr(&u8g2, x, MENU_ENTRY_BASE, s);
  u8g2_DrawHLine(&u8g2, 0, MENU_LINE_Y, u8g2_GetDisplayWidth(&u8g2));

  if(selected)
    u8g2_DrawButtonFrame(&u8g2, 0, MENU_ENTRY_BASE, U8G2_BTN_INV,
	 u8g2_GetDisplayWidth(&u8g2), 1, 1);
  
  // draw the rest with normal font
  u8g2_SetFont(&u8g2, font_helvR08_te);
}

static char *menuentry_get_label(config_menu_entry_t *entry) {
  if(entry->type == CONFIG_MENU_ENTRY_MENU)
    return entry->menu->label;
  if(entry->type == CONFIG_MENU_ENTRY_FILESELECTOR)
    return entry->fsel->label;
  if(entry->type == CONFIG_MENU_ENTRY_LIST)
    return entry->list->label;
  if(entry->type == CONFIG_MENU_ENTRY_BUTTON)
    return entry->button->label;
  if(entry->type == CONFIG_MENU_ENTRY_IMAGE)
    return entry->image->label;
  if(entry->type == CONFIG_MENU_ENTRY_TOGGLE)
    return entry->toggle->label;
  if(entry->type == CONFIG_MENU_ENTRY_RANGE)
    return entry->range->label;
  
  return NULL;
}

static int menu_get_list_length(config_menu_entry_t *entry) {
  int len = 0;
  config_listentry_t *le = entry->list->listentries;
  while(le) {
    len++;
    le = le->next;
  }
  return len;
}
  
static char *menu_get_listentry(config_menu_entry_t *entry, int value) {
  if(!entry || entry->type != CONFIG_MENU_ENTRY_LIST) return NULL;

  config_listentry_t *le = entry->list->listentries;
  while(le) {
    if(le->value == value)
      return le->label;
    le = le->next;
  }

  return NULL;
}

static void menu_draw_entry(config_menu_entry_t *entry, int row, bool selected) {
  menu_debugf("row %d: %s '%s'", row,
	      config_menuentry_get_type_str(entry),
	      menuentry_get_label(entry));

  // all menu entries use some kind of label
  char *s = menuentry_get_label(entry);
  int ypos = MENU_LINE_Y+MENU_ENTRY_H + MENU_ENTRY_H * row;
  int width = u8g2_GetDisplayWidth(&u8g2);
  
  // all menu entries are a plain text
  u8g2_DrawStr(&u8g2, 1, ypos, s);
    
  // prepare highlight
  int hl_w = width;

  // handle second string for list entries
  if(entry->type == CONFIG_MENU_ENTRY_LIST) {
    // get matching variable
    int value = menu_variable_get(entry->list->id);
    char *str = menu_get_listentry(entry, value);

    if(str) {
      // right align entry
      int sw = u8g2_GetStrWidth(&u8g2, str) + 1;
      if(sw > width/2) sw = width/2;
      u8g2_DrawStr(&u8g2, width-sw, ypos, str);
    }
		  
    hl_w = width/2;
  }
  
  // some entries have a small icon to the right    
  else if(entry->type == CONFIG_MENU_ENTRY_MENU)
    u8g2_DrawXBM(&u8g2, hl_w-8, ypos-8, 8, 8, icn_right_bits);

  else if(entry->type == CONFIG_MENU_ENTRY_FILESELECTOR) {
    // icon depends if floppy is inserted
    u8g2_DrawXBM(&u8g2, hl_w-MENU_ENTRY_BASE, ypos-8, 8, 8,
		 sdc_get_image_name(entry->fsel->index)?icn_floppy_bits:icn_empty_bits);
  }
  
  else if(entry->type == CONFIG_MENU_ENTRY_TOGGLE) 
    u8g2_DrawXBM(&u8g2, hl_w-MENU_ENTRY_BASE, ypos-8, 8, 8,
		 menu_variable_get(entry->toggle->id)?icn_on_bits:icn_off_bits);
  
  if(entry->type == CONFIG_MENU_ENTRY_IMAGE) {
    const unsigned char *icon = sdc_get_image_name(entry->image->index+MAX_DRIVES)?icn_floppy_bits:
      entry->image->none_icn?entry->image->none_icn:
      icn_empty_bits;
    
    u8g2_DrawXBM(&u8g2, hl_w-MENU_ENTRY_BASE, ypos-8, 8, 8, icon);
  }
    
  else if(entry->type == CONFIG_MENU_ENTRY_RANGE) {
    char str[5];  // max length 5 for "-100\0"
    
    // draw range value
    int value = menu_variable_get(entry->range->id);
    sprintf(str, "%d", value);

    // right align entry
    int sw = u8g2_GetStrWidth(&u8g2, str) + 1;
    if(sw > width/2) sw = width/2;
    u8g2_DrawStr(&u8g2, width-sw, ypos, str);

    // in "normal" menu mode, the entire range is highlighted when
    // selected. In "edit" mode only the value is highlighted
    if(entry->range->edit) {    
      // only highlight the value
      hl_w = u8g2_GetStrWidth(&u8g2, str) + 1;      
    }
  }
    
  if(selected)
    u8g2_DrawButtonFrame(&u8g2, width-hl_w, ypos, U8G2_BTN_INV, hl_w, 1, 1);
}

// Draws msg centered in lines no wider than the display, from y_in down, and
// returns the y below the last line. With y_in 0 it only measures. A '\n' ends
// a line, the rest breaks at spaces, and a word wider than the display is split.
static int menu_wrap_text(int y_in, const char *msg) {
  const int width = u8g2_GetDisplayWidth(&u8g2);
  char line[80];
  int y = y_in;

  u8g2_SetFont(&u8g2, font_helvR08_te);
  if(!*msg) return y + 11;   // an empty message still takes one line

  while(*msg) {
    size_t take = 0;   // characters that fit for sure
    size_t gap  = 0;   // last space among them, 0 = none
    size_t i;

    while(*msg == ' ') msg++;                        // a line never starts with a space
    if(*msg == '\n') { y += 11; msg++; continue; }   // an empty line
    if(!*msg) break;

    // take characters until the line is too wide, the buffer is full or the text ends
    for(i = 0; msg[i] && msg[i] != '\n' && i < sizeof(line) - 1; i++) {
      line[i]     = msg[i];
      line[i + 1] = '\0';
      if(u8g2_GetStrWidth(&u8g2, line) > width) break;
      if(msg[i] == ' ') gap = i;
      take = i + 1;
    }

    // stopped inside a word with a space before it: break at the space instead.
    // Stopped at a space: everything before it fits, the line ends right there.
    if(msg[i] && msg[i] != '\n' && msg[i] != ' ' && gap) take = gap;
    if(take == 0) take = 1;   // even one character is too wide, it goes out anyway
    while(take > 1 && msg[take - 1] == ' ') take--;   // spaces at the end would shift the centering

    line[take] = '\0';
    if(y_in) u8g2_DrawStr(&u8g2, (width - u8g2_GetStrWidth(&u8g2, line)) / 2, y, line);
    y += 11;

    // the next line starts after the '\n' that ended this one
    msg += take;
    while(*msg == ' ') msg++;
    if(*msg == '\n') msg++;
  }

  return y;
}

// draw a dialog box
static bool dialog_opened_osd = false;
static TimerHandle_t dialog_disappear_timer = NULL;  
static char network_ipaddr[16];
static bool network_was_connected = false;

static bool menu_dialog_is_open(void) {
  if(!dialog_disappear_timer) return false;  // no timer -> no dialog
  return xTimerIsTimerActive(dialog_disappear_timer) != pdFALSE;
}

static void menu_dialog_timeout(__attribute__((unused)) TimerHandle_t arg) {
  menu_debugf("Close dialog");
  if(dialog_opened_osd) osd_enable(OSD_INVISIBLE);    
  else                  menu_do(0);
}

// the timer's way in: nothing happens once the session is going
static void menu_dialog_timer(TimerHandle_t arg) {
  if(!sw_enter()) return;
  if(dialog_opened_osd || menu_state) menu_dialog_timeout(arg);
  sw_leave();
}

static void menu_dialog_close(void) {
  // only a dialog that is on the screen: closing one long gone would hide the
  // menu, if that dialog had opened it
  if(!menu_dialog_is_open()) return;
  xTimerStop(dialog_disappear_timer, 0);
  menu_dialog_timeout(NULL);
}
  
static void menu_draw_dialog_for(const char *title, const char *msg,
                                  TickType_t duration) {
  // check if osd is already visible
  if(!menu_dialog_is_open()) {
    dialog_opened_osd = !osd_is_visible();
    if(dialog_opened_osd) osd_enable(OSD_VISIBLE);
  }

  if(!dialog_disappear_timer)
    dialog_disappear_timer = xTimerCreate("Dialog timer", duration, pdFALSE,
					   NULL, menu_dialog_timer);
  else
    xTimerChangePeriod(dialog_disappear_timer, duration, 0);
  xTimerStart(dialog_disappear_timer, 0);
  
  u8g2_ClearBuffer(&u8g2);

  // MENU_LINE_Y is the height of the title incl line
  int y = (64 - MENU_LINE_Y - menu_wrap_text(0, msg))/2;
  
  u8g2_SetFont(&u8g2, u8g2_font_helvB08_tr);
  
  int width = u8g2_GetDisplayWidth(&u8g2);
  int swid = u8g2_GetStrWidth(&u8g2, title);
 
  // draw title in bold and seperator line
  u8g2_DrawStr(&u8g2, (width-swid)/2, y+MENU_ENTRY_BASE, title);
  u8g2_DrawHLine(&u8g2, (width-swid)/2, y+MENU_ENTRY_H, swid);

  u8g2_SetFont(&u8g2, font_helvR08_te);

  menu_wrap_text(y+23, msg);
  
  u8g2_SendBuffer(&u8g2);
}

void menu_draw_dialog(const char *title, const char *msg) {
  menu_draw_dialog_for(title, msg, pdMS_TO_TICKS(2000));
}

static void menu_draw(const config_menu_t *menu, int selected, int scroll) {
  u8g2_ClearBuffer(&u8g2);
 
  // =============== draw a regular menu =================
  menu_debugf("drawing '%s'", menu->label);  
    
  // draw the title
  menu_draw_title(menu->label, !menu_is_root(menu), selected == 0);

  config_menu_entry_t *entry = menu->entries;
  for(int i=0;i<scroll;i++) entry=entry->next;  // skip first "scroll" entries
  for(int i=0;i<4 && entry;i++,entry=entry->next)           // then draw up to four entries
    menu_draw_entry(entry, i, selected == scroll+i+1);    
  
  u8g2_SendBuffer(&u8g2);
}

static void menu_fsel_draw(const char *label, sdc_dir_entry_t *dir, int selected, int scroll) {
  u8g2_ClearBuffer(&u8g2);

  // =============== draw a fileselector =================    
  menu_debugf("drawing '%s'", label);
  
  menu_draw_title(label, true, selected == 0);
  menu_timer_enable(false);
  fs_scroll_cur = -1;

  // draw up to four entries
  for(int i=0;i<4 && i<dir_len(dir)-scroll;i++) {            
    menu_debugf("file %s", dir_entry(dir, i+scroll)->name);
    menu_fs_draw_entry(i, dir_entry(dir, i+scroll));
  }
  u8g2_SendBuffer(&u8g2);
}

static void menu_custom_draw(config_custom_t *custom, int selected, int scroll) {
  u8g2_ClearBuffer(&u8g2);

  // =============== draw a custom dialog =================    
  menu_debugf("drawing custom '%s' (%d)", custom->label, selected);

  // title is a regular entry
  menu_draw_title(custom->label, true, selected == 0);

  if(custom->draw)
    custom->draw();
  
  u8g2_SendBuffer(&u8g2);
}

void menu_goto(const config_menu_t *menu) {
  menu_push();
  
  // prepare menu state ...
  menu_state->menu = menu;
  menu_state->selected = 1;
  menu_state->scroll = 0;
  menu_state->type = MENU_TYPE_MENU;
}

static void menu_file_selector_open(config_menu_entry_t *entry) {
  menu_debugf("menu_file_selector_open()");

  // the file selector can either be opened from disk image file
  // selectors or from rom image selectors  
  if(entry->type == CONFIG_MENU_ENTRY_IMAGE) {
    menu_debugf("opening rom image selector");
    fsel_state.ext = entry->image->ext;
    fsel_state.index = entry->image->index + MAX_DRIVES;  // the images are stored after the drives
    fsel_state.none_str = entry->image->none_str;
    fsel_state.none_icn = entry->image->none_icn;
    fsel_state.action = entry->image->action;
  } else {
    menu_debugf("opening drive image selector");
    fsel_state.ext = entry->fsel->ext;
    fsel_state.index = entry->fsel->index;
    fsel_state.none_str = NULL;
    fsel_state.none_icn = NULL;
    fsel_state.action = entry->fsel->action;
  }
    
  // The file selector usually works on the sd card as that is what
  // the cores are reading data from. But cores may be loaded from
  // USB as well. The file selectors default path will begin with
  // "/usb" in that case

  // Initialize current working directory if needed
  if(!sdc_get_cwd(fsel_state.index)) {
    bool is_usb = strncasecmp(entry->fsel->def, "/usb", 4) == 0;
    
    // check if USB is to be used but isn't present
    if(is_usb && (disk_status(1) != RES_OK)) {
      menu_draw_dialog("USB Error", "No USB mass storage device connected!");
      return;
    }

    sdc_set_cwd(fsel_state.index, is_usb?"/usb":"/sd");
  }

  // IMAGE and file selectors are both drawn by the fileselector routines
  menu_push();
  menu_state->label = (entry->type == CONFIG_MENU_ENTRY_IMAGE)?entry->image->label:entry->fsel->label;
  menu_state->selected = 1;
  menu_state->scroll = 0;
  menu_state->type = MENU_TYPE_FILESELECTOR;
  
  // scan file system
  menu_state->dir = sdc_readdir(fsel_state.index, NULL, (void*)fsel_state.ext);
  // try to jump to current file. Get the current image name and path
  char *name = sdc_get_image_name(fsel_state.index);
  if(name) {
    debugf("trying to jump to %s", name);
    // try to find name in file list
    for(int i=0;i<dir_len(menu_state->dir);i++) {
      if(strcmp(dir_entry(menu_state->dir, i)->name, name) == 0) {
	debugf("found preset entry %d", i);
	
	// file found, adjust entry and offset
	menu_state->selected = i+1;
	
	if(dir_len(menu_state->dir) > 4 && menu_state->selected > 3) {
	  debugf("more than 4 files and selected is > 3");
	  if(menu_state->selected < dir_len(menu_state->dir)-1) menu_state->scroll = menu_state->selected - 3;
	  else                                                  menu_state->scroll = dir_len(menu_state->dir)-4;
	}
      }
    }
  }  
}

// all other entries in step down
static void menu_pop(void) {
  menu_debugf("menu_pop()");

  // "pop"ing the root menu means to hide it. This will only
  // happen in single button mode with the roots title
  if(!menu_state->prev) {
    osd_enable(OSD_INVISIBLE);
    return;
  }

  // neither should this as we never really close the
  // root menu
  if(menu_state->menu == cfg->menu) {
    vPortFree(menu_state);
    menu_state = NULL;
    return;
  }

  // de-chain first entry
  menu_state_t *m = menu_state;
  menu_state = menu_state->prev;
  vPortFree(m);
}

static void menu_fileselector_select(sdc_dir_entry_t *entry) {
  int drive = fsel_state.index;
  menu_debugf("%s %d: file selected '%s'", drive>=MAX_DRIVES?"IMG":"DRV",
	      drive>=MAX_DRIVES?drive-MAX_DRIVES:drive, entry->name);
    
  // stop any scroll timer that might be running
  menu_timer_enable(false);
    
  if(entry->is_dir) {
    if(entry->name[0] == '/') {
      // User selected the "No Disk" entry
      // return to parent form
      menu_pop();
      // Eject
      sdc_image_open(drive, NULL);
    } else {	
      // check if we are going up one dir and try to select the
      // directory we are coming from
      char *prev = NULL; 
      if(strcmp(entry->name, "..") == 0) {
	prev = strrchr(sdc_get_cwd(drive), '/');
	if(prev) prev++;
      }

      menu_state->selected = 1;   // start by highlighting '..'
      menu_state->scroll = 0;
      menu_state->dir = sdc_readdir(drive, entry->name, (void*)fsel_state.ext);	
      
      // prev is still valid, since sdc_readdir doesn't free the old string when going
      // up one directory. Instead it just terminates it in the middle	
      if(prev) {
	menu_debugf("up to %s", prev);
	
	// try to find previous dir entry in current dir	  
	for(int i=0;i<dir_len(menu_state->dir);i++) {
	  if(dir_entry(menu_state->dir, i)->is_dir && strcmp(dir_entry(menu_state->dir, i)->name, prev) == 0) {
	    // file found, adjust entry and offset
	    menu_state->selected = i+1;

	    if(dir_len(menu_state->dir) > 4 && menu_state->selected > 3) {
	      if(menu_state->selected < dir_len(menu_state->dir) - 1) menu_state->scroll = menu_state->selected - 3;
	      else                                                    menu_state->scroll = menu_state->selected - 5;
	    }
	  }
	}
      }
    }
  } else {
    // request insertion of this image
    sdc_image_open(drive, entry->name);
    
    // return to parent form
    menu_pop();

    // check if this is a drive image selection and run action if yes. Image selectors
    // work differently and do an IRQ driven transfer in the background. The action is there executed
    // ocne the transfer itself is done.
    if(drive<MAX_DRIVES && fsel_state.action)
      sys_run_action(fsel_state.action);
  }
}

void menu_run_current_image_action(void) {
  // Note: The download may also have been triggered when loading config from
  // ini file. We may need to find the right action in that case as well.
  // The same is true for mounted disk images
  
  if(!menu_state) return;

  // the current menu state will be a open file selector if the image transfer
  // has been started through the OSD by the user
  if(menu_state->type != MENU_TYPE_FILESELECTOR) {
    menu_debugf("finished download was ini file triggered during boot");

    if(!sdc_check_for_pending_image_uploads()) {
      menu_debugf("no more image uploads pending");

      sys_run_action_by_name("ready");
    }
      
    return;
  }

  // fsel index should be >= MAX_DRIVES and < MAX_DRIVES+MAX_IMAGES as it
  // should point to an image selector
  if(fsel_state.index < MAX_DRIVES || fsel_state.index >= MAX_DRIVES+MAX_IMAGES) return;

  // run the file selector action if one is present
  if(fsel_state.action)
    sys_run_action(fsel_state.action);

}

// user has pressed esc to go back one level
static void menu_back(void) {
  // when in range edit mode, back leaves edit mode
  config_menu_entry_t *entry = menu_get_selected_entry();
  if(entry && entry->type == CONFIG_MENU_ENTRY_RANGE && entry->range->edit) {
    entry->range->edit = false;
    return;
  }							  

  // stop doing the scroll timer
  menu_timer_enable(false);

  // are we in the root menu?
  if(menu_state->menu == cfg->menu)
    osd_enable(OSD_INVISIBLE);
  else {
    // are we in fileselector?
    if(menu_state->type == MENU_TYPE_FILESELECTOR) {
      // search for ".." in current dir
      sdc_dir_entry_t *entry = NULL;
      for(int i=0;i<dir_len(menu_state->dir);i++)
	if(!strcmp(dir_entry(menu_state->dir, i)->name, ".."))
	  entry = dir_entry(menu_state->dir, i);
      
      // if there was one, go up. Else quit the file selector
      if(entry) menu_fileselector_select(entry);
      else      menu_pop();
    } else
      menu_pop();
  }
}

// user has selected a menu entry
static void menu_select(void) {
  // when in range edit mode, select leaves edit mode
  config_menu_entry_t *entry = menu_get_selected_entry();
  if(entry && entry->type == CONFIG_MENU_ENTRY_RANGE && entry->range->edit) {
    entry->range->edit = false;
    return;
  }							  

  // if the title was selected, then goto parent form
  if(menu_state->selected == 0) {
    menu_pop();
    return;
  }

  // in fileselector
  if(menu_state->type == MENU_TYPE_FILESELECTOR) {
    menu_fileselector_select(dir_entry(menu_state->dir, menu_state->selected-1));
    return;
  }
  
  menu_debugf("Selected: %s '%s'", config_menuentry_get_type_str(entry), menuentry_get_label(entry));

  switch(entry->type) {
  case CONFIG_MENU_ENTRY_FILESELECTOR:
    // user has choosen a file selector
    menu_file_selector_open(entry);
    break;
    
  case CONFIG_MENU_ENTRY_MENU:
#ifdef HTTP_CORE_MENU_AVAILABLE
    // re-fetch the catalog every time this specific submenu is
    // entered, so it reflects whatever's currently on the server
    if(entry->menu == &http_core_submenu)
      http_core_refresh_catalog();
#endif
    menu_goto(entry->menu);
    break;

  case CONFIG_MENU_ENTRY_LIST: {
    // user has choosen a selection list
    int value = menu_variable_get(entry->list->id) + 1;
    int list_length = menu_get_list_length(entry);
    if(value >= list_length) value = 0;    
    menu_variable_set(entry->list->id, value);

    // check if there's an action connected to changing this
    // list. This e.g. happens when changing system settings is
    // meant to trigger a (cold) boot
    if(entry->list->action)
      sys_run_action(entry->list->action);

  } break;

  case CONFIG_MENU_ENTRY_BUTTON:
    if(entry->button->action)
      sys_run_action(entry->button->action);
    break;
	
  case CONFIG_MENU_ENTRY_IMAGE:
    // user has choosen an image selector
    menu_file_selector_open(entry);
    break;
    
  case CONFIG_MENU_ENTRY_TOGGLE:
    menu_variable_set(entry->toggle->id, !menu_variable_get(entry->toggle->id));
    if(entry->toggle->action)
      sys_run_action(entry->toggle->action);
    break;

  case CONFIG_MENU_ENTRY_RANGE:
    // selecting a range entry enables changing its value
    entry->range->edit = true;
    break;
    
  default:
    menu_debugf("unknown %s", config_menuentry_get_type_str(entry));    
  }
}

// timer implementing key repeat
static TimerHandle_t menu_key_repeat_timer = NULL;  
static int menu_key_last_event = -1;

static void menu_key_repeat(__attribute__((unused)) TimerHandle_t arg) { 
  if(menu_key_last_event >= 0) {
  
    if(menu_key_last_event == MENU_EVENT_UP)     menu_entry_go(-1);
    if(menu_key_last_event == MENU_EVENT_DOWN)   menu_entry_go( 1);

    if(menu_key_last_event == MENU_EVENT_PGUP)   menu_entry_go(-4);
    if(menu_key_last_event == MENU_EVENT_PGDOWN) menu_entry_go( 4);

    if(menu_state->type == MENU_TYPE_MENU)
      menu_draw(menu_state->menu, menu_state->selected, menu_state->scroll);
    else if(menu_state->type == MENU_TYPE_FILESELECTOR)
      menu_fsel_draw(menu_state->label, menu_state->dir, menu_state->selected, menu_state->scroll);
    else if(menu_state->type == MENU_TYPE_CUSTOM)
      menu_custom_draw(menu_state->custom, menu_state->selected, menu_state->scroll);
  
    xTimerChangePeriod( menu_key_repeat_timer, pdMS_TO_TICKS(100), 0);
    xTimerStart( menu_key_repeat_timer, 0 );
  }
}
  
static void menu_key_repeat_tick(TimerHandle_t arg) {
  if(!sw_enter()) return;
  if(menu_state) menu_key_repeat(arg);
  sw_leave();
}

void menu_stop_repeat(void) {
  xTimerStop(menu_key_repeat_timer, 0);
  menu_key_last_event = -1;
}

static const config_menu_t system_menu_main, trouble_menu;   // defined with their entries

// ---- opening the system menu: begin (system/tests/menu_system) ----

// true while the system menu's first page is anywhere on the menu's stack
static bool menu_is_systemmenu(void) {
  for(menu_state_t *ms = menu_state; ms; ms = ms->prev)
    if(ms->type == MENU_TYPE_MENU && ms->menu == &system_menu_main)
      return true;
  return false;
}

// Takes the system menu, and whatever was opened from it, off the stack: the
// core's own menu is left as it was.
static void menu_leave_systemmenu(void) {
  if(!menu_is_systemmenu()) return;
  menu_timer_enable(false);
  while(menu_is_systemmenu()) {
    menu_state_t *m = menu_state;
    menu_state = m->prev;
    vPortFree(m);
  }
}

// F11: the system menu, at its top with "Launch to Menu" selected, whatever was
// left open in it before; closes it if it is on the screen. Shift+F11: the same,
// but opened at Troubleshooting.
static void menu_system_key(bool trouble) {
  menu_dialog_close();
  if(!trouble && osd_is_visible() && menu_is_systemmenu()) {    // pressed again
    menu_leave_systemmenu();
    osd_enable(OSD_INVISIBLE);
    return;
  }
  menu_leave_systemmenu();
  menu_goto(&system_menu_main);
  if(trouble) menu_goto(&trouble_menu);         // "back" leads to the top
  menu_do(0);   // drawn before it is shown
  if(!osd_is_visible()) osd_enable(OSD_VISIBLE);
}

// ---- opening the system menu: end ----

void menu_do(int event) {
  //
  if(menu_dialog_is_open()) {
    // if the dialog is open, then any key event will close it
    if((event >= MENU_EVENT_UP) && (event <= MENU_EVENT_BACK))
      menu_dialog_close();

    return;
  }

  // -1 is a timer event used to scroll the current file name if it's to long
  // for the OSD
  if(event < 0) {
    if(cfg) {
      if(menu_state->type == MENU_TYPE_FILESELECTOR)
	menu_fs_scroll_entry();
    }
      
    return;
  }
  
  menu_debugf("do %d", event);
  
  if(event)  {
#ifdef HTTP_CORE_MENU_AVAILABLE
    // the menu core has no settings of its own for the overlay to show
    if(event == MENU_EVENT_TOGGLE && !osd_is_visible() && menu_loader_core()) {
      menu_leave_systemmenu();
      osd_enable(OSD_VISIBLE);
      menu_goto(&system_menu_main);
      event = 0;
    } else
#endif
    if(event == MENU_EVENT_TOGGLE) {
      if(!osd_is_visible()) {
	menu_leave_systemmenu();        // this key is for the core's own menu
	osd_enable(OSD_VISIBLE);
      } else {
	menu_timer_enable(false);
	osd_enable(OSD_INVISIBLE);
	return;  // return now to prevent OSD from being drawn, again
      }
    }

    // a key release event just stops any repeat timer
    if(event == MENU_EVENT_KEY_RELEASE) {
      menu_stop_repeat();
      return;
    }

    // UP/DOWN PGUP and PGDOWN have a repeat
    if(event == MENU_EVENT_UP || event == MENU_EVENT_DOWN ||
       event == MENU_EVENT_PGUP || event == MENU_EVENT_PGDOWN) {
      
      if(menu_key_repeat_timer) {
	menu_key_last_event = event;
	xTimerChangePeriod( menu_key_repeat_timer, pdMS_TO_TICKS(500), 0);
	xTimerStart( menu_key_repeat_timer, 0 );
      }
    }
    
    if(event == MENU_EVENT_UP)     menu_entry_go(-1);
    if(event == MENU_EVENT_DOWN)   menu_entry_go( 1);

    if(event == MENU_EVENT_PGUP)   menu_entry_go(-4);
    if(event == MENU_EVENT_PGDOWN) menu_entry_go( 4);

    if(event == MENU_EVENT_SELECT) menu_select();
    if(event == MENU_EVENT_BACK)   menu_back();
  }

  // if no dialog is open, then draw menu/fsel
  if(!menu_dialog_is_open()) {  
    if(menu_state->type == MENU_TYPE_MENU)
      menu_draw(menu_state->menu, menu_state->selected, menu_state->scroll);
    else if(menu_state->type == MENU_TYPE_FILESELECTOR)
      menu_fsel_draw(menu_state->label, menu_state->dir, menu_state->selected, menu_state->scroll);  
    else if(menu_state->type == MENU_TYPE_CUSTOM)
      menu_custom_draw(menu_state->custom, menu_state->selected, menu_state->scroll);
  }
}

TimerHandle_t menu_timer_handle;
// queue to forward key press events from USB to MENU
QueueHandle_t menu_queue = NULL;

void menu_timer_enable(bool on) {
  if(on) xTimerStart(menu_timer_handle, 0);
  else   xTimerStop(menu_timer_handle, 0);
}

// a 25Hz timer that can be activated by the menu whenever animations
// are displayed and which should be updated constantly
static void menu_timer(__attribute__((unused)) TimerHandle_t pxTimer) {
  static long msg = -1;
  xQueueSendToBack(menu_queue, &msg,  ( TickType_t ) 0);
}


static void menu_handle_latin1(uint8_t code) {
  // this function receives lagtin1 encoded keyboard events and
  // is meant to be used for complex text input in custom dialogs  
  if(code > 31) menu_debugf("menu_handle_latin1(%d/%c)", code, code);
  else          menu_debugf("menu_handle_latin1(%d)", code);
}

// After a start the system finds the network and the USB devices. Notices of
// that would cover the first core, so only what appears later is announced.
#define STARTUP_NOTICES_AFTER  pdMS_TO_TICKS(45000)

static bool menu_starting_up(void) {
  return xTaskGetTickCount() < STARTUP_NOTICES_AFTER;
}

#ifdef HTTP_CORE_MENU_AVAILABLE
static void tang_loader_func(void);    // defined with its menu entry
#endif
static void menu_handle_event(long cmd) {
    if(cmd == MENU_EVENT_SYSTEM) {
      menu_debugf("system menu requested");
      menu_system_key(false);
    } else

    if(cmd == MENU_EVENT_TROUBLE) {
      menu_system_key(true);
    } else

    // catch some non-user controlled events here

#ifdef HTTP_CORE_MENU_AVAILABLE
    if(cmd == MENU_EVENT_LOADER) {
      if(!menu_loader_core()) {
        // opening the menu makes a core write its save: give it the time
        if(!osd_is_visible()) osd_enable(OSD_VISIBLE);
        menu_draw_dialog("Tang Loader", "Going back ...");
        vTaskDelay(pdMS_TO_TICKS(1500));
        tang_loader_func();
      }
    } else
    if(cmd == MENU_EVENT_BENCH_LOAD) {
      menu_bench_load();
    } else
#endif


    if(cmd == MENU_EVENT_NETWORK_GOT_IP) {
      char message[32];
      snprintf(message, sizeof(message), "IP: %s", network_ipaddr);
      if(!menu_starting_up())
        menu_draw_dialog_for("Network", message, pdMS_TO_TICKS(5000));
    } else if(cmd == MENU_EVENT_NETWORK_DISCONNECTED) {
      menu_draw_dialog_for("Network", "disconnected", pdMS_TO_TICKS(3000));
    } else
  if(cmd == MENU_EVENT_USB_MOUNTED) {
      menu_debugf("USB mount event");

      vTaskDelay(100);

      static FATFS usb_fs;
      FRESULT fres;
      if ( (fres = f_mount(&usb_fs, "/usb", 1)) != FR_OK ) menu_debugf("/usb mount failed: %d", fres);
      else {
	menu_debugf("/usb mounted");
	if(!menu_starting_up())
	  menu_draw_dialog("USB", "A USB mass storage device has been detected!");
      }
    } else if(cmd == MENU_EVENT_USB_UMOUNTED) {
      if (f_unmount("/usb") != FR_OK )	menu_debugf("/usb unmount failed");
      else	                        menu_debugf("/usb unmounted");
      menu_draw_dialog("USB", "A USB mass storage device has been removed!");
    }

    else if((cmd & 0xffffff00) == MENU_EVENT_KEY_LATIN1)
      menu_handle_latin1(cmd & 0xff);

    else
      menu_do(cmd);
}

static void menu_task(__attribute__((unused)) void *parms) {
  menu_debugf("task running");

  // wait for user events
  while(1) {
    // receive events from usb    
    long cmd;
    xQueueReceive(menu_queue, &cmd, 0xffffffffUL);
    menu_debugf("command %04lx", cmd);

    // A session still starting is waited for. An event from before a change of
    // core, or one that turned up while it was under way, belongs to the menu
    // that was there: dropped (or a "back to the menu" would act on the next
    // core). News of sticks and the network is kept: it is about the system.
    unsigned came_in = sw_generation();
    bool stale = sw_pending() &&
                 cmd != MENU_EVENT_USB_MOUNTED && cmd != MENU_EVENT_USB_UMOUNTED &&
                 cmd != MENU_EVENT_NETWORK_GOT_IP &&
                 cmd != MENU_EVENT_NETWORK_DISCONNECTED;
    while(!sw_enter()) vTaskDelay(pdMS_TO_TICKS(10));
    if(!stale && sw_generation() == came_in && cfg && menu_state)
      menu_handle_event(cmd);
    sw_leave();
  }
}

TaskHandle_t menu_handle = NULL;

void menu_init(void) {
  menu_debugf("Initializing");

  // Called as each core session starts. Tasks, timers and the queue are made
  // once; the variables and the menu's stack belong to the session.
  // answers the loader core's requests; idle with any other core
#if defined(PICO_RP2040) || defined(PICO_RP2350)
  static TaskHandle_t loader_handle = NULL;
  if(!loader_handle) {
#ifdef ENABLE_CORE_STORE
    menu_stage_lock = xSemaphoreCreateMutex();
#endif
#ifdef MENU_MUSIC
    music_lock = xSemaphoreCreateMutex();
#endif
    xTaskCreate(loader_task, (char*)"loader", 4096, NULL, configMAX_PRIORITIES-10,
                &loader_handle);
  }
#endif

  // check if a config was loaded. If no, use the legacy menu
  if(!cfg) {
    menu_debugf("Warning: No core config found. Is this an old legacy core?");
    return;
  }

  // a config was loaded, use that
  menu_debugf("Using configured menu");

  menu_debugf("Setting up variables");
  menu_setup_variables();
    
  menu_debugf("Processing init action");
  sys_run_action_by_name("init");

  menu_goto(cfg->menu);    

  // create a one shot timer for key repeat
  if(!menu_key_repeat_timer)
    menu_key_repeat_timer = xTimerCreate( "Key repeat timer", pdMS_TO_TICKS(500), pdFALSE,
					  NULL, menu_key_repeat_tick);
    
  // switch MCU controlled leds off
  sys_set_leds(0x00);
  
  // create a 25 Hz timer that frequently wakes the OSD thread
  // allowing for animations
  if(!menu_timer_handle)
    menu_timer_handle = xTimerCreate("Menu scroll timer", pdMS_TO_TICKS(40), pdTRUE,
				     NULL, menu_timer);
  
  if(!menu_handle) {
    // message queue from USB to OSD
    menu_queue = xQueueCreate(10, sizeof( long ) );
  
    // start a thread for the on screen display    
    xTaskCreate(menu_task, (char *)"menu_task", 3072, NULL, configMAX_PRIORITIES-3, &menu_handle);
  }

  // At this point, the USB may already be ready. But since the
  // menu task wasn't ready by now, it never had a chance to be mounted properly.
  // (Once only: later changes of a stick are announced as they happen.)
  static bool usb_looked_at = false;
  if(!usb_looked_at && mcu_hw_usb_msc_present()) {
    menu_debugf("triggering delayed USB init");
    menu_notify(MENU_EVENT_USB_MOUNTED);
  }
  usb_looked_at = true;
}

// queue an event for the menu task
void menu_notify(unsigned long msg) {
  if(menu_queue) 
    xQueueSendToBackFromISR(menu_queue, &msg,  ( TickType_t ) 0);
  else
    menu_debugf("menu_notify(): queue/menu task not ready!");
}

void menu_notify_ip(const char *ipaddr) {
  snprintf(network_ipaddr, sizeof(network_ipaddr), "%s", ipaddr);
  network_was_connected = true;
  menu_notify(MENU_EVENT_NETWORK_GOT_IP);
}

void menu_notify_network_disconnected(void) {
  // only report a disconnect if we had reported an ip address before
  if(!network_was_connected) return;
  network_was_connected = false;
  menu_notify(MENU_EVENT_NETWORK_DISCONNECTED);
}

static unsigned char menu_joystick_before = 0;

void menu_joystick_state(unsigned char state) {
  if(state != menu_joystick_before) {
    static unsigned long msg;
    menu_debugf("Joystick state change to %02x", state);

    msg = 0;
    if(state & 0x08) msg = MENU_EVENT_UP;      
    if(state & 0x04) msg = MENU_EVENT_DOWN;      
    if(state & 0x02) msg = MENU_EVENT_BACK;      
    if(state & 0x10) msg = MENU_EVENT_SELECT;
    if(state & 0x20) msg = MENU_EVENT_BACK;
    if(!msg) msg = MENU_EVENT_KEY_RELEASE;
    menu_notify(msg);

    menu_joystick_before = state;
  }
}

// ===========  "single button" menu control ================

// The menu is only controlled through the single OSD hw button
// whenever no keyboard or gamepad is connected.

// three events are supported:
// <200ms: next menu entry
// >200ms and < 3s: select menu entry
// >3s: up one menu level

static TickType_t menu_button_last_event = 0;
static TimerHandle_t menu_button_timer = NULL;

static void menu_button_timer_handler(__attribute__((unused)) TimerHandle_t arg) {
  menu_debugf("button timer event");

  menu_notify(MENU_EVENT_BACK);
  menu_notify(MENU_EVENT_KEY_RELEASE);
  menu_button_last_event = 0;
}

void menu_button_state(unsigned char state) {
  menu_debugf("Button state %02x", state);

  if(mcu_hw_hid_present()) {
    if(state & 0x01) {
      // with keyboard and/or gamepad detected implement the same behaviour as
      // previous versions had
      menu_notify(MENU_EVENT_TOGGLE);
    }
  } else {
    static unsigned char prev_state = 0;

    if(state != prev_state) {
      menu_debugf("Button state change to %02x", state);

      // button has been pressed?
      if(state & 1) {
	// show the osd if it's closed
	if(!osd_is_visible())
	  menu_notify(MENU_EVENT_TOGGLE);
	else {	
	  menu_button_last_event = xTaskGetTickCount();
	  
	  if(!menu_button_timer)
	    menu_button_timer = xTimerCreate( "Button timer", pdMS_TO_TICKS(3000), pdFALSE,
					      NULL, menu_button_timer_handler);
	  
	  xTimerStart(menu_button_timer, 0);
	}
      } else if(menu_button_last_event) {
	xTimerStop(menu_button_timer, 0);

	// button action depends on press duration
	TickType_t len = xTaskGetTickCount() - menu_button_last_event;
	if(len > pdMS_TO_TICKS(200)) {
	  menu_notify(MENU_EVENT_SELECT);
	  menu_notify(MENU_EVENT_KEY_RELEASE);
	} else {
	  menu_notify(MENU_EVENT_DOWN);
	  menu_notify(MENU_EVENT_KEY_RELEASE);
	}
	menu_button_last_event = 0;
      }
	
      prev_state = state;
    }
  }
}

#ifndef SOFTWARE_BUILD
#define SOFTWARE_BUILD 0        // set by system/build.sh (pico/BUILD_NUMBER)
#endif
#ifdef ENABLE_CORE_STORE
static mu_t *menu_updater(void);
static int menu_update_offer;           // what the status sector says
#endif

/* ================= system menu =================== */

/*  For simplicity and flexibility, the system menu is
    not strictly bound to use the menu structures. Instead
    it can use programmatically designed dialogs.

    Its about box is an example for this.
*/

static int about_length(void) {
  // return the number of selectable items inside the about dialog.
  return 0;
}

static void about_draw(void) {
  // this is where the project this is built on is named, and the board
  // described: five lines, a little closer together than a menu's
  char board[40];
  static const char *const cards[] = { "?", "FAT12", "FAT16", "FAT32", "exFAT" };
  int type = sdc_fs_type();
  const char *link = "";
#ifdef USE_USB_JTAG
  link = tuh_ftdi_mounted() ? "  Link OK" : "  No link";
#endif
  snprintf(board, sizeof(board), "Card %s%s", cards[type >= 0 && type <= 4 ? type : 0], link);
#ifdef ENABLE_CORE_STORE
  // the menu's builds and checksums, the software's build, and the card
  char installed[40], on_card[40], software[40];
  const mu_kept_t *k = menu_updater()->kept;
  uint32_t build = k->flash_build;
  if(!build && k->card_known && k->card_crc == k->flash_crc) build = k->card_build;
  if(k->flash_known)
    snprintf(installed, sizeof(installed), "Menu %lu %08lX",
             (unsigned long)build, (unsigned long)k->flash_crc);
  else snprintf(installed, sizeof(installed), "Menu not read");
  if(k->card_known)
    snprintf(on_card, sizeof(on_card), "Card %lu %08lX%s",
             (unsigned long)k->card_build, (unsigned long)k->card_crc,
             !k->flash_known ? "" : k->flash_crc == k->card_crc ? " =" : " !=");
  else snprintf(on_card, sizeof(on_card), "Card menu not read");
  snprintf(software, sizeof(software), "Software %d  %s", SOFTWARE_BUILD, __DATE__);
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 10, installed);
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 20, on_card);
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 30, software);
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 40, "(c) MiSTle Team, mistle-dev");
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 50, board);
#else
  u8g2_DrawStr(&u8g2, 20, MENU_LINE_Y + 10, "FPGA Companion");
  u8g2_DrawStr(&u8g2, 5, MENU_LINE_Y + 20, "(c) 2026 the MiSTle Team");
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 30, "http://github.com/mistle-dev");
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 40, "Built " __DATE__);
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 50, board);
#endif
}

const static config_custom_t about = {
  .label = "About",
  .length = about_length,
  .draw = about_draw
};

static void about_func(void) {
  menu_debugf("About");

  // push a custom menu
  menu_push();
  menu_state->type = MENU_TYPE_CUSTOM;
  menu_state->custom = &about;
  menu_state->selected = 0;
  menu_state->scroll = 0;
}

static const config_action_command_t about_exec = {
  .code = CONFIG_ACTION_COMMAND_EXEC,
  .exec = about_func
};

static const config_action_t about_action = {
  .name = "about",
  .commands = (config_action_command_t*)&about_exec
};

static const config_button_t about_btn = {
  .label = "About",
  .action = (config_action_t*)&about_action
};


// the system menu is hard coded as it doesn't need to
// be modified by the running core


// gowin_get_jtag_log() (see gowin.c) only ever returns non-NULL on
// RP2040/RP2350 - other ENABLE_JTAG boards (BL616-based) log to
// /usb/jtag_log.txt instead, so this OSD entry would always show
// "No log since last power cycle" there even after a real failure
#if defined(ENABLE_JTAG) && (defined(PICO_RP2040) || defined(PICO_RP2350))
#define JTAG_LOG_OSD_AVAILABLE
#endif

#ifdef JTAG_LOG_OSD_AVAILABLE
// Shows the log captured during the last core-load attempt (see
// gowin_get_jtag_log()). Core-load deliberately tears down the USB
// host task, so that log can't be written to a file on the same USB
// stick being read from - it's kept in RAM that survives the
// subsequent soft reset instead, and shown here on demand.
// the display is 64px tall and MENU_ENTRY_H apart, 4 rows (0-3) max -
// row 4 clips off the bottom edge, which every other screen in this
// file avoids (none draws past row 3). JTAGLOG_FIRST_LOG_ROW +
// JTAGLOG_MAX_LINES - 1 must never exceed 3.
#ifdef USE_USB_JTAG
#define JTAGLOG_MAX_LINES  1
#else
#define JTAGLOG_MAX_LINES  2
#endif
#define JTAGLOG_LINE_CHARS 24
#define JTAGLOG_FIRST_LOG_ROW (JTAGLOG_MAX_LINES == 1 ? 3 : 2)

static int jtaglog_length(void) {
  return 0;
}

static void jtaglog_draw(void) {
  // row 1 always shows the IP, if any, so the log can be pulled over
  // the network (see jtaglog_server_task) without having to catch a
  // transient boot-time dialog
  char ipline[JTAGLOG_LINE_CHARS+1];
  if(network_was_connected)
    snprintf(ipline, sizeof(ipline), "IP: %s", network_ipaddr);
  else
    snprintf(ipline, sizeof(ipline), "IP: (no network)");
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 1*MENU_ENTRY_H, ipline);

#ifdef USE_USB_JTAG
  // row 2: whether the Tang Nano's onboard USB-JTAG bridge is
  // currently enumerated and mounted - the fastest possible check
  // that the USB cable/wiring is even working, before attempting a
  // full core load
  u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + 2*MENU_ENTRY_H,
               tuh_ftdi_mounted() ? "USB-JTAG: mounted" : "USB-JTAG: not found");
#endif

  const char *log = gowin_get_jtag_log();
  if(!log || !log[0]) {
#ifdef USE_USB_JTAG
    // only row 3 is free here (row 2 is the USB-JTAG mount status
    // above), so this has to fit on one line, unlike the two-line
    // version below
    u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + (JTAGLOG_FIRST_LOG_ROW)*MENU_ENTRY_H, "No log since boot.");
#else
    u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + (JTAGLOG_FIRST_LOG_ROW)*MENU_ENTRY_H, "No log since last");
    u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + (JTAGLOG_FIRST_LOG_ROW+1)*MENU_ENTRY_H, "power cycle.");
#endif
    return;
  }

  // count lines, then skip ahead so only the last
  // JTAGLOG_MAX_LINES are shown (the end of the log is what
  // matters most for diagnosing a failure)
  int total = 0;
  for(const char *p = log; *p; p++) if(*p == '\n') total++;

  const char *p = log;
  int skip = total > JTAGLOG_MAX_LINES ? total - JTAGLOG_MAX_LINES : 0;
  while(skip > 0) {
    const char *nl = strchr(p, '\n');
    if(!nl) break;
    p = nl + 1;
    skip--;
  }

  int row = JTAGLOG_FIRST_LOG_ROW;
  while(*p && row <= JTAGLOG_FIRST_LOG_ROW + JTAGLOG_MAX_LINES - 1) {
    char buf[JTAGLOG_LINE_CHARS+1];
    int n = 0;
    while(p[n] && p[n] != '\n' && n < JTAGLOG_LINE_CHARS) { buf[n] = p[n]; n++; }
    buf[n] = '\0';
    u8g2_DrawStr(&u8g2, 0, MENU_LINE_Y + row*MENU_ENTRY_H, buf);
    row++;
    const char *nl = strchr(p, '\n');
    if(!nl) break;
    p = nl + 1;
  }
}

static const config_custom_t jtaglog_custom = {
  .label = "JTAG Log",
  .length = jtaglog_length,
  .draw = jtaglog_draw
};

static void jtaglog_func(void) {
  menu_debugf("JTAG Log");
  menu_push();
  menu_state->type = MENU_TYPE_CUSTOM;
  menu_state->custom = &jtaglog_custom;
  menu_state->selected = 0;
  menu_state->scroll = 0;
}

static const config_action_command_t jtaglog_exec = {
  .code = CONFIG_ACTION_COMMAND_EXEC,
  .exec = jtaglog_func
};

static const config_action_t jtaglog_action = {
  .name = "jtaglog",
  .commands = (config_action_command_t*)&jtaglog_exec
};

static const config_button_t jtaglog_btn = {
  .label = "Show JTAG Log",
  .action = (config_action_t*)&jtaglog_action
};
#endif

// Dev convenience: lets anyone with physical keyboard access to the
// OSD drop the companion straight into its UF2 mass-storage
// bootloader (see mcu_hw_reboot_bootsel()), skipping the physical
// BOOTSEL-button unplug/replug cycle during firmware iteration. Not
// gated behind an "insecure" build flag like the network debug
// tools: it requires the same physical access the rest of this menu
// already does, no worse than the existing "reconfigure"/core-switch
// entries that already reboot the board.
#if defined(PICO_RP2040) || defined(PICO_RP2350)
#define BOOTSEL_MENU_AVAILABLE

static void bootsel_func(void) {
  menu_debugf("Reboot to BOOTSEL");
  mcu_hw_reboot_bootsel();
}

static const config_action_command_t bootsel_exec = {
  .code = CONFIG_ACTION_COMMAND_EXEC,
  .exec = bootsel_func
};

static const config_action_t bootsel_action = {
  .name = "bootsel",
  .commands = (config_action_command_t*)&bootsel_exec
};

static const config_button_t bootsel_btn = {
  .label = "Reboot to BOOTSEL",
  .action = (config_action_t*)&bootsel_action
};
#endif // BOOTSEL_MENU_AVAILABLE

// cores loaded straight from the web server, without a card or a stick
#if defined(PICO_RP2040) || defined(PICO_RP2350)
#define HTTP_CORE_MENU_AVAILABLE
#endif

#ifdef HTTP_CORE_MENU_AVAILABLE
// The development web server. Set HTTP_CORE_HOST at build time
// (system/build.sh) or change the default; a name ending in .local is found
// by multicast DNS, so it keeps working when the Mac's address changes.
#ifndef HTTP_CORE_SERVER
#define HTTP_CORE_SERVER "http://tang.local:18090/"
#endif
#define HTTP_CATALOG_PATH "catalog.txt"
// The server in use ends in '/': the one above, or the one chosen on the
// loader's Network page (server_setup.h)
#ifdef ENABLE_CORE_STORE
#define server_url() (ss_url()[0] ? ss_url() : HTTP_CORE_SERVER)
#else
#define server_url() HTTP_CORE_SERVER
#endif
// The Pico's heap is small (about 100 KB, task stacks included): a 16 KB
// buffer for the catalog once failed to allocate. A catalog is a few hundred
// bytes.
#define HTTP_CATALOG_MAX_SIZE 4096

// Rebuilt from the server's catalog each time the menu is opened, so adding a
// core needs no new firmware.
static char **http_core_urls = NULL;    // one malloc'd string per entry
static char **http_core_labels = NULL;  // one malloc'd string per entry
static int http_core_count = 0;

static config_button_t *http_core_btns = NULL;
static config_action_command_t *http_core_execs = NULL;
static config_action_t *http_core_actions = NULL;
static config_menu_entry_t *http_core_entries = NULL;

static void menu_forget_launch(void);    // defined with the launcher

// a core from the server, by hand or for a test: asked for by address
static __attribute__((noinline)) void menu_change_to(const char *url) {
  sw_request_t r = { .kind = SW_LOAD_HTTP };
  if(strlen(url) >= sizeof(r.url)) return;
  strcpy(r.url, url);
  core_change(&r);
}

static void http_core_func(void) {
  // menu_state->selected tracks which entry in this submenu is
  // highlighted when the user presses select - index 0 is always the
  // menu's own title row (used to go back to the parent), so the
  // first real entry is 1
  int idx = menu_state->selected - 1;
  if(idx < 0 || idx >= http_core_count) return;

  menu_debugf("Load core via HTTP: %s", http_core_urls[idx]);
  menu_forget_launch();
  menu_change_to(http_core_urls[idx]);
}

// Timed test load used to measure the USB transfer (see mcu_hw.c "BENCH").
static void menu_bench_load(void) {
#ifdef USE_USB_JTAG
  if(usb_jtag_burst_setting == 0) mcu_hw_erase_test(); // does not return
#endif
  char url[SS_URL + 16];
  snprintf(url, sizeof(url), "%sa500.bin", server_url());
  menu_change_to(url);
}

static void http_core_catalog_free(void) {
  for(int i=0;i<http_core_count;i++) {
    if(http_core_urls)   vPortFree(http_core_urls[i]);
    if(http_core_labels) vPortFree(http_core_labels[i]);
  }
  if(http_core_urls)    { vPortFree(http_core_urls);    http_core_urls = NULL; }
  if(http_core_labels)  { vPortFree(http_core_labels);  http_core_labels = NULL; }
  if(http_core_btns)    { vPortFree(http_core_btns);    http_core_btns = NULL; }
  if(http_core_execs)   { vPortFree(http_core_execs);   http_core_execs = NULL; }
  if(http_core_actions) { vPortFree(http_core_actions); http_core_actions = NULL; }
  if(http_core_entries) { vPortFree(http_core_entries); http_core_entries = NULL; }
  http_core_count = 0;
}

// shown when the catalog can't be fetched/parsed, so the menu isn't
// just silently empty - re-opening the menu retries the fetch
static void http_core_error_func(void) {}
static const config_action_command_t http_core_error_exec = {
  .code = CONFIG_ACTION_COMMAND_EXEC, .exec = http_core_error_func
};
static const config_action_t http_core_error_action = {
  .name = "httpcoreerr", .commands = (config_action_command_t*)&http_core_error_exec
};
static const config_button_t http_core_error_btn = {
  .label = "(server not reachable)", .action = (config_action_t*)&http_core_error_action
};
static const config_menu_entry_t http_core_error_entry = {
  .type = CONFIG_MENU_ENTRY_BUTTON, .button = (config_button_t*)&http_core_error_btn
};

static config_menu_t http_core_submenu = {
  .label = "From Server",
  .entries = (config_menu_entry_t*)&http_core_error_entry  // until a fetch succeeds
};

// Fetches HTTP_CORE_SERVER HTTP_CATALOG_PATH - plain text, one entry
// per line as "Label|filename.bin" ('#'-prefixed lines and blank
// lines ignored) - and rebuilds the dynamic menu list above. Called
// right before entering this menu (see menu_select()'s
// CONFIG_MENU_ENTRY_MENU case), so the catalog is always current.
static void http_core_refresh_catalog(void) {
  http_core_catalog_free();
  http_core_submenu.entries = (config_menu_entry_t*)&http_core_error_entry;

  char url[SS_URL + 32];
  snprintf(url, sizeof(url), "%s%s", server_url(), HTTP_CATALOG_PATH);

  void *http = NULL;
  uint32_t size = 0;
  if(!mcu_hw_http_get_open(url, &http, &size)) {
    menu_debugf("http catalog: fetch of %s failed", url);
    return;
  }
  if(size == 0 || size > HTTP_CATALOG_MAX_SIZE) {
    menu_debugf("http catalog: bad size %lu", (unsigned long)size);
    mcu_hw_http_get_close(http);
    return;
  }

  char *text = pvPortMalloc(size + 1);
  if(!text) {
    menu_debugf("http catalog: out of memory (text buf)");
    mcu_hw_http_get_close(http);
    return;
  }

  uint32_t got = 0;
  while(got < size) {
    int n = mcu_hw_http_get_read(http, (uint8_t*)text + got, (int)(size - got));
    if(n <= 0) break;
    got += (uint32_t)n;
  }
  mcu_hw_http_get_close(http);

  if(got != size) {
    menu_debugf("http catalog: short read (%lu of %lu)", (unsigned long)got, (unsigned long)size);
    vPortFree(text);
    return;
  }
  text[got] = '\0';

  // count usable lines first, so the entry arrays can be allocated
  // at exactly the right size in one shot
  int count = 0;
  for(char *p = text; *p; ) {
    char *nl = strchr(p, '\n');
    if(p[0] && p[0] != '#' && p[0] != '\r') count++;
    p = nl ? nl + 1 : p + strlen(p);
  }

  if(count == 0) {
    menu_debugf("http catalog: no entries found in manifest");
    vPortFree(text);
    return;
  }

  http_core_urls    = pvPortMalloc(sizeof(char*) * count);
  http_core_labels  = pvPortMalloc(sizeof(char*) * count);
  http_core_btns    = pvPortMalloc(sizeof(config_button_t) * count);
  http_core_execs   = pvPortMalloc(sizeof(config_action_command_t) * count);
  http_core_actions = pvPortMalloc(sizeof(config_action_t) * count);
  http_core_entries = pvPortMalloc(sizeof(config_menu_entry_t) * count);
  if(!http_core_urls || !http_core_labels || !http_core_btns ||
     !http_core_execs || !http_core_actions || !http_core_entries) {
    menu_debugf("http catalog: out of memory (entry arrays)");
    http_core_catalog_free();
    vPortFree(text);
    return;
  }
  memset(http_core_urls, 0, sizeof(char*) * count);
  memset(http_core_labels, 0, sizeof(char*) * count);

  int i = 0;
  for(char *p = text; *p && i < count; ) {
    char *nl = strchr(p, '\n');
    if(nl) *nl = '\0';
    size_t linelen = strlen(p);
    if(linelen > 0 && p[linelen-1] == '\r') p[linelen-1] = '\0';

    if(p[0] && p[0] != '#') {
      char *bar = strchr(p, '|');
      if(bar) {
        *bar = '\0';
        const char *label = p;
        const char *filename = bar + 1;

        char fullurl[SS_URL + 96];
        snprintf(fullurl, sizeof(fullurl), "%s%s", server_url(), filename);

        char *urlcopy = pvPortMalloc(strlen(fullurl) + 1);
        char *labelcopy = pvPortMalloc(strlen(label) + 1);
        if(urlcopy && labelcopy) {
          strcpy(urlcopy, fullurl);
          strcpy(labelcopy, label);
          http_core_urls[i] = urlcopy;
          http_core_labels[i] = labelcopy;

          http_core_execs[i].code = CONFIG_ACTION_COMMAND_EXEC;
          http_core_execs[i].exec = http_core_func;
          http_core_execs[i].next = NULL;

          http_core_actions[i].name = "httpcore";
          http_core_actions[i].commands = &http_core_execs[i];
          http_core_actions[i].next = NULL;

          http_core_btns[i].label = labelcopy;
          http_core_btns[i].action = &http_core_actions[i];

          http_core_entries[i].type = CONFIG_MENU_ENTRY_BUTTON;
          http_core_entries[i].button = &http_core_btns[i];
          http_core_entries[i].next = NULL; // fixed up below once i is final

          i++;
        } else {
          if(urlcopy) vPortFree(urlcopy);
          if(labelcopy) vPortFree(labelcopy);
        }
      }
    }
    p = nl ? nl + 1 : p + strlen(p);
  }

  vPortFree(text);

  if(i == 0) {
    menu_debugf("http catalog: no valid \"label|file\" lines parsed");
    http_core_catalog_free();
    return;
  }

  // chain the entries actually built (i may be less than count if
  // some lines failed to allocate)
  for(int j=0;j<i-1;j++) http_core_entries[j].next = &http_core_entries[j+1];
  http_core_entries[i-1].next = NULL;

  http_core_count = i;
  http_core_submenu.entries = &http_core_entries[0];
  menu_debugf("http catalog: %d entries loaded from %s", i, url);
}

// Images for the core about to be loaded, applied by main.c after the Pico's
// reboot: /sd/_pending_drive<slot>.txt holds the file for that slot.
#define PENDING_SLOTS 8
static bool menu_write_pending(int slot, const char *name) {
  char path[32];
  FIL f;
  UINT bw;
  snprintf(path, sizeof(path), "/sd/_pending_drive%d.txt", slot);
  sdc_lock();
  bool ok = f_open(&f, path, FA_CREATE_ALWAYS | FA_WRITE) == FR_OK;
  if(ok) {
    f_write(&f, name, strlen(name), &bw);
    f_write(&f, "\n", 1, &bw);
    f_close(&f);
  }
  sdc_unlock();
  return ok;
}

// Deleting files has been seen to fail on this card (the file stays), so the
// name inside is blanked first: an empty first line is ignored by main.c.
void menu_discard_pending(const char *path) {
  FIL f;
  UINT bw;
  sdc_lock();
  if(f_open(&f, path, FA_OPEN_EXISTING | FA_WRITE) == FR_OK) {
    f_write(&f, "\n", 1, &bw);
    f_close(&f);
    f_unlink(path);
  }
  sdc_unlock();
}

static void menu_clear_pending(void) {
  char path[32];
  for(int slot = 0; slot < PENDING_SLOTS; slot++) {
    snprintf(path, sizeof(path), "/sd/_pending_drive%d.txt", slot);
    menu_discard_pending(path);
  }
}

// the two server folders run by the Master System / Game Gear core
static bool menu_sega_system(const char *system) {
  return !strcmp(system, "Master%20System") || !strcmp(system, "Game%20Gear");
}

// Which slot of a core a game file belongs in. The Commodore cores take
// cartridges, programs and tapes in slots of their own (their XML
// configuration); everything else is a disk or ROM in slot 0.
static int menu_game_slot(const char *system, const char *name) {
  bool c16 = !strcmp(system, "Commodore%2016");
  const char *dot = strrchr(name, '.');
  // the Master System / Game Gear core takes Game Gear cartridges in slot 2
  if(dot && !strcasecmp(dot, ".gg") && menu_sega_system(system)) return 2;
  // the Mac's hard disks are its third drive (SCSI #0 in the core's menu)
  if(dot && !strcmp(system, "Mac") && !strcasecmp(dot, ".vhd")) return 2;
  if(dot && (c16 || !strcmp(system, "Commodore%2064") || !strcmp(system, "VIC-20"))) {
    if(!strcasecmp(dot, ".crt") || (c16 && !strcasecmp(dot, ".bin"))) return 1;
    if(!strcasecmp(dot, ".prg")) return 2;
    if(!strcasecmp(dot, ".tap")) return 4;
  }
  // Amstrad CPC: tapes go into the tape slot of the core's menu
  if(dot && !strcmp(system, "Amstrad%20CPC") &&
     (!strcasecmp(dot, ".cdt") || !strcasecmp(dot, ".tzx"))) return 2;
  return 0;
}

// Two disk games: "name_a"/"name_b" and "...disk1"/"...disk2". Writes the
// other disk's name and says whether the given one is the second.
static bool menu_disk_partner(const char *name, char *other, size_t cap,
                              bool *is_second) {
  const char *dot = strrchr(name, '.');
  if(!dot || strlen(name) >= cap) return false;
  strcpy(other, name);
  size_t stem = (size_t)(dot - name);
  char *last = other + stem - 1;
  if(stem >= 5 && !strncasecmp(last - 4, "disk", 4) && (*last == '1' || *last == '2')) {
    *is_second = *last == '2';
    *last = *is_second ? '1' : '2';
    return true;
  }
  if(stem >= 3 && last[-1] == '_' && strchr("aAbB", *last)) {
    *is_second = *last == 'b' || *last == 'B';
    *last ^= 3;               // a<->b, A<->B
    return true;
  }
  return false;
}

// For a launch of local_name (in /sd/library): if the game has a second disk,
// fetches it if necessary and leaves it as the pending image for drive 1, with
// the first disk in local_name. Without the partner nothing changes.
// (not inlined: its buffers must not stay on the launcher's stack while the
// core is loaded)
static __attribute__((noinline))
void menu_add_second_disk(const char *prefix, const char *payload,
                                 char *local_name, size_t cap) {
  static char other[300];     // static: only the launcher task comes here
  bool is_second;
  if(!menu_disk_partner(payload, other, sizeof(other), &is_second)) return;

  // the same naming as for the chosen file: the system, then the path
  static char name[300], path[320];
  const char *slash = strchr(prefix, '/');
  int len = snprintf(name, sizeof(name), "library/%.*s_",
                     (int)(slash ? slash - prefix : (int)strlen(prefix)), prefix);
  for(size_t i = 0; other[i] && len > 0 && (size_t)len < sizeof(name) - 1; i++)
    name[len++] = (other[i] == '/') ? '_' : other[i];
  if(len <= 0 || (size_t)len >= sizeof(name)) return;
  name[len] = 0;
  snprintf(path, sizeof(path), "/sd/%s", name);

  FIL f;
  sdc_lock();
  bool have = f_open(&f, path, FA_OPEN_EXISTING | FA_READ) == FR_OK;
  if(have) f_close(&f);
  sdc_unlock();
  if(!have) {
    static char url[600];
    snprintf(url, sizeof(url), "%s%s/%s", server_url(), prefix, other);
    if(mcu_hw_http_download_to_file(url, path) != HTTP_DL_OK) {
      // do not leave half a file behind for the next launch to use
      sdc_lock();
      f_unlink(path);
      sdc_unlock();
      return;
    }
  }

  if(menu_write_pending(1, is_second ? local_name : name) &&
     is_second && strlen(name) < cap)
    strcpy(local_name, name);     // the first disk goes into drive 0
}

bool menu_loader_core(void) {
  return cfg && cfg->name && !strcmp(cfg->name, "TangLoader");
}

static const ls_platform_t loader_platform;

// the loader's file (loader_proto.h): created in one piece the first time
static void menu_create_loader_file(void) {
  static const uint8_t zeros[512] = {0};
  FIL f;
  UINT done;
  sdc_lock();
  if(f_open(&f, "/sd/" LP_FILE, FA_OPEN_ALWAYS | FA_WRITE) == FR_OK) {
    if(f_size(&f) != LP_FILE_SECTORS * 512u) {
      f_lseek(&f, 0);
      f_truncate(&f);
      f_expand(&f, LP_FILE_SECTORS * 512u, 1);   // contiguous if it can be
      f_lseek(&f, 0);
      for(int i = 0; i < LP_FILE_SECTORS; i++)
        f_write(&f, zeros, sizeof(zeros), &done);
    }
    f_close(&f);
  }
  sdc_unlock();
}

// Each start of the loader core begins with no request and nothing pending.
void menu_loader_prepare(void) {
  menu_create_loader_file();
  menu_forget_launch();
  ls_start(&loader_platform);
#ifdef ENABLE_CORE_STORE
  menu_update_offer = LP_OFFER_NONE;
  mu_session(menu_updater());
#endif
  menu_clear_pending();
}

// back to the loader core, the menu: cores/loader.bin from the server
static void menu_go_home(void);    // defined with the launcher

static void tang_loader_func(void) {
  menu_draw_dialog("Menu", "Loading...");
  menu_go_home();
  // the change is under way (or, with restarts, this is not reached)
}

static const config_action_command_t tang_loader_exec = { .code = CONFIG_ACTION_COMMAND_EXEC, .exec = tang_loader_func };
static const config_action_t tang_loader_action = { .name = "tangloader", .commands = (config_action_command_t*)&tang_loader_exec };
static const config_button_t tang_loader_btn = { .label = "Launch to Menu", .action = (config_action_t*)&tang_loader_action };

// The NES core keeps a cartridge's battery RAM in a file mounted in slot 1,
// a raw copy of the RAM (the usual .sav). It cannot create the file, so this
// does: 32 KB of zeros, which also holds the 8 KB most games use. Gives the
// name for the pending file, relative to /sd, or false if the game has no
// battery or the file cannot be had.
#define NES_SAVE_BYTES 32768
static __attribute__((noinline))
bool menu_nes_save(const char *local_path, const char *local_name,
                   char *save, size_t cap) {
  static FIL f;                   // only the launcher task comes here
  static FILINFO info;
  static char path[320];
  uint8_t header[16];
  UINT done = 0;

  sdc_lock();
  bool battery = false;
  if(f_open(&f, local_path, FA_OPEN_EXISTING | FA_READ) == FR_OK) {
    battery = f_read(&f, header, sizeof(header), &done) == FR_OK &&
      done == sizeof(header) && !memcmp(header, "NES\x1a", 4) && (header[6] & 2);
    f_close(&f);
  }
  sdc_unlock();
  if(!battery) return false;

  // "library/NES_Zelda.nes" -> "saves/NES_Zelda.sav"
  const char *base = strrchr(local_name, '/');
  base = base ? base + 1 : local_name;
  const char *dot = strrchr(base, '.');
  int stem = dot ? (int)(dot - base) : (int)strlen(base);
  if(snprintf(save, cap, "saves/%.*s.sav", stem, base) >= (int)cap) return false;
  snprintf(path, sizeof(path), "/sd/%s", save);

  sdc_lock();
  // an existing file of at least 8 KB is the game's save: never touch it
  bool ok = f_stat(path, &info) == FR_OK && info.fsize >= 8192;
  if(!ok) {
    static const uint8_t zeros[512] = {0};
    f_mkdir("/sd/saves");         // FR_EXIST after the first time
    if(f_open(&f, path, FA_CREATE_ALWAYS | FA_WRITE) == FR_OK) {
      f_expand(&f, NES_SAVE_BYTES, 1);          // contiguous if it can be
      f_lseek(&f, 0);
      for(int i = 0; i < NES_SAVE_BYTES / 512; i++)
        f_write(&f, zeros, sizeof(zeros), &done);
      f_close(&f);                // seen to report failure although done
    }
    ok = f_stat(path, &info) == FR_OK && info.fsize == NES_SAVE_BYTES;
  }
  sdc_unlock();
  return ok;
}

// Game Boy battery saves: one file per cartridge file name, in /sd/saves.
#define GB_SAVE_BYTES (128u * 1024u)

// "library/Game%20Boy_x.gb" or "x.gbc" -> "x.sav"; makes /sd/saves/x.sav,
// filled with FF, if there is none. False: not a Game Boy file, or no file.
static bool menu_gb_save(const char *rom, char *name, size_t cap) {
  static char path[320];
  static FIL f;
  static uint8_t block[512];
  static FILINFO info;

  const char *base = strrchr(rom, '/');
  base = base ? base + 1 : rom;
  const char *dot = strrchr(base, '.');
  if(!dot || (strcasecmp(dot, ".gb") && strcasecmp(dot, ".gbc"))) return false;
  int n = snprintf(name, cap, "%.*s.sav", (int)(dot - base), base);
  if(n <= 0 || (size_t)n >= cap || n > FF_MAX_LFN) return false;
  snprintf(path, sizeof(path), "/sd/saves/%s", name);

  sdc_lock();
  f_mkdir("/sd/saves");                 // FR_EXIST after the first is expected
  bool have = f_stat(path, &info) == FR_OK;
  if(!have && f_open(&f, path, FA_CREATE_NEW | FA_WRITE) == FR_OK) {
    memset(block, 0xff, sizeof(block));
    UINT done = 0;
    for(unsigned i = 0; i < GB_SAVE_BYTES / sizeof(block); i++)
      if(f_write(&f, block, sizeof(block), &done) != FR_OK || done != sizeof(block))
        break;
    f_close(&f);       // has reported failure on this card although it worked
    have = f_stat(path, &info) == FR_OK && info.fsize == GB_SAVE_BYTES;
  }
  sdc_unlock();
  return have;
}

// Master System / Game Gear (32 KB) and Mega Drive (64 KB): a save file per game
// in /saves (not in /library, whose files the loader lists as games). The core
// cannot create or grow a file, so it is made here the first time, filled with FF,
// in one piece if the card allows, and never written by the Pico again. Gives its
// name relative to /sd, or false if it cannot be had.
#define SMS_SAVE_BYTES 32768
#define MD_SAVE_BYTES  65536
static __attribute__((noinline))
bool menu_blank_save(const char *local_name, char *save, size_t cap,
                     unsigned bytes) {
  static char path[320];          // only the launcher task comes here
  static uint8_t blank[512];
  static FILINFO info;
  static FIL f;

  const char *base = strrchr(local_name, '/');
  base = base ? base + 1 : local_name;
  int len = snprintf(save, cap, "saves/%s.sav", base);
  if(len <= 0 || (size_t)len >= cap || len - 6 > FF_MAX_LFN) return false;
  snprintf(path, sizeof(path), "/sd/%s", save);

  sdc_lock();
  f_mkdir("/sd/saves");           // FR_EXIST after the first time
  // a file with anything in it is the game's save: never touch it
  bool ok = f_stat(path, &info) == FR_OK && info.fsize >= 512;
  if(!ok && f_open(&f, path, FA_CREATE_ALWAYS | FA_WRITE) == FR_OK) {
    memset(blank, 0xff, sizeof(blank));
    UINT done = 0;
    f_expand(&f, bytes, 1);                       // contiguous if it can be
    f_lseek(&f, 0);
    for(unsigned i = 0; i < bytes / 512; i++)
      f_write(&f, blank, sizeof(blank), &done);
    f_close(&f);                  // seen to report failure although done
    ok = f_stat(path, &info) == FR_OK && info.fsize == bytes;
  }
  sdc_unlock();
  return ok;
}

static void menu_game_progress(uint32_t done, uint32_t total) {
  ls_progress("THE GAME", done, total);
}

// Fetches the game "payload" of the server folder "prefix" (both URL encoded)
// if the card does not have it, and asks for it to be started with its system's
// core. NULL then (see loader_service.h); otherwise the reason.
#ifdef ENABLE_CORE_STORE
// ---- cores kept on the card, staged in the Pico's flash (core_store.h) -----

// the card, as cs_stage() reads it
static int menu_core_read(void *file, uint8_t *into, int want) {
  UINT got = 0;
  sdc_lock();
  FRESULT fr = f_read((FIL *)file, into, (UINT)want, &got);
  sdc_unlock();
  return fr == FR_OK ? (int)got : -1;
}

// how far a download has got, shown by the menu that asked for the launch
static void menu_system_progress(uint32_t done, uint32_t total) {
  ls_progress("THE SYSTEM", done, total);
}

// ---- the card's copies of server files (card_copy.h) -------------------------
static FIL cc_file;     // too big for the stack; the loader's task alone uses it

static int cc_read(void *context, const char *path, void *into, int max) {
  (void)context;
  UINT done = 0;
  int got = -1;
  sdc_lock();
  if(f_open(&cc_file, path, FA_OPEN_EXISTING | FA_READ) == FR_OK) {
    got = f_read(&cc_file, into, (UINT)max, &done) == FR_OK ? (int)done : 0;
    f_close(&cc_file);
  }
  sdc_unlock();
  return got;
}

static bool cc_write(void *context, const char *path, const void *from, int bytes) {
  (void)context;
  UINT done = 0;
  bool good = false;
  sdc_lock();
  if(f_open(&cc_file, path, FA_CREATE_ALWAYS | FA_WRITE) == FR_OK) {
    // this card reports errors on closing although the file is written
    good = f_write(&cc_file, from, (UINT)bytes, &done) == FR_OK && done == (UINT)bytes;
    f_close(&cc_file);
  }
  sdc_unlock();
  return good;
}

static void cc_remove(void *context, const char *path) {
  (void)context;
  sdc_lock();
  f_unlink(path);
  sdc_unlock();
}

static long cc_size(void *context, const char *path) {
  (void)context;
  static FILINFO info;
  sdc_lock();
  long size = f_stat(path, &info) == FR_OK ? (long)info.fsize : -1;
  sdc_unlock();
  return size;
}

static bool cc_look(void *context, const char *url, uint32_t *size, char date[CC_DATE]) {
  (void)context;
  void *http = NULL;
  if(!mcu_hw_network_up() || !mcu_hw_http_get_open(url, &http, size)) return false;
  snprintf(date, CC_DATE, "%s", mcu_hw_http_get_modified(http));
  mcu_hw_http_get_close(http);
  return true;
}

static bool cc_no_look(void *context, const char *url, uint32_t *size,
                       char date[CC_DATE]) {
  (void)context; (void)url; (void)size; (void)date;
  return false;
}

static bool cc_download_core(void *context, const char *url, const char *path) {
  (void)context;
  sdc_lock();
  f_mkdir("/sd/cores");     // FR_EXIST after the first is expected
  sdc_unlock();
  mcu_hw_download_progress = menu_system_progress;
  http_download_result_t got = mcu_hw_http_download_to_file(url, path);
  mcu_hw_download_progress = NULL;
  return got == HTTP_DL_OK;
}

// /sd/cores/<System>.core is the system's core, and <System>.ver beside it holds
// "<size> <the server's date>". Brings the card up to date if the server
// answers; without it the card's copy is used. Sets *on_card when the card has
// the core to load (path and key then name it). Returns what to tell the user,
// or NULL to carry on.
// With ask false the server is not asked: only what the card holds is told of.
static const char *menu_core_on_card(const char *system_name, const char *url,
                                     char *path, size_t path_cap, char *key,
                                     uint32_t *size, bool *on_card, bool ask) {
  static const cc_env_t env = { NULL, cc_read, cc_write, cc_remove, cc_size,
                                cc_look, cc_download_core };
  static const cc_env_t held = { NULL, cc_read, cc_write, cc_remove, cc_size,
                                 cc_no_look, cc_download_core };
  static char name[48], ver[80];
  static cc_result_t r;
  *on_card = false;
  size_t n = 0;     // the system's name as the card shows it: %20 is a space
  for(const char *p = system_name; *p && n < sizeof(name) - 1; p++) {
    if(!strncmp(p, "%20", 3)) { name[n++] = ' '; p += 2; }
    else name[n++] = *p;
  }
  name[n] = 0;
  snprintf(path, path_cap, "/sd/cores/%s.core", name);
  snprintf(ver, sizeof(ver), "/sd/cores/%s.ver", name);

  card_copy_refresh(ask ? &env : &held, url, path, ver, CS_MAX_CORE, false, &r);
  if(!r.server && !r.have) return "CANNOT GET THIS SYSTEM FROM THE SERVER";
  if(r.have) {
    snprintf(key, CS_KEY, "%s %lu %s", name, (unsigned long)r.size, r.date);
    *size = r.size;
    *on_card = true;
  }
  return NULL;      // not on the card: it is loaded straight from the server
}

// A load straight after the flash has been written fails (board, 2026-11-27:
// every first start of a system came back to the menu, and the same again, with
// the slot already written, worked). So after writing, the system restarts and
// loads the staged core as it comes up. Kept over that restart:
#define STAGED_LOAD 0x53544c44u
typedef struct {
  uint32_t magic;
  uint32_t size;
  char key[CS_KEY];
  char url[SW_URL];
} staged_load_t;
static staged_load_t __uninitialized_ram(staged_load);

#ifdef ENABLE_CORE_SWITCH
void menu_staged_arm(const sw_request_t *r) {
  staged_load.size = r->size;
  snprintf(staged_load.key, sizeof(staged_load.key), "%s", r->key);
  snprintf(staged_load.url, sizeof(staged_load.url), "%s", r->url);
  staged_load.magic = STAGED_LOAD;
}

void menu_staged_disarm(void) { staged_load.magic = 0; }
#endif

static void menu_staged_load_task(__attribute__((unused)) void *params) {
  cs_io_t io = {0};
  if(mcu_hw_core_store_flash(&io) && cs_holds(&io, staged_load.key, staged_load.size) &&
     mcu_hw_jtag_wait(10000))
    mcu_hw_upload_core_staged(cs_data(&io), staged_load.size, staged_load.url);
  mcu_hw_reset();               // it could not be done: start normally
}

// Called while the system comes up, before the files left for the drives are
// read: they belong to the core that is about to be loaded. True if a load has
// been taken over, which ends in another restart.
bool menu_staged_load(void) {
  if(staged_load.magic != STAGED_LOAD) return false;
  staged_load.magic = 0;        // first, so that it is tried only once
  staged_load.key[CS_KEY - 1] = 0;
  staged_load.url[sizeof(staged_load.url) - 1] = 0;
  return xTaskCreate(menu_staged_load_task, "staged", 6144, NULL,
                     configMAX_PRIORITIES-3, NULL) == pdPASS;
}

// Stages the card's core, unless the slot has it already, and asks for it to be
// loaded. (With a restart on every change, a load does not return, and neither
// does a restart.)
typedef enum {
  CARD_NOT_STAGED,      // it could not be: load it some other way
  CARD_ASKED,           // the change is under way
  CARD_REFUSED          // another change is under way already
} card_load_t;

// One task at a time in the slot (menu_stage_lock), and nobody once a change is
// under way: what it is about to load must stay as it is.

static __attribute__((noinline))
card_load_t menu_load_from_card(const char *path, const char *key, uint32_t size,
                                const char *url) {
  cs_io_t io = {0};
  if(!mcu_hw_core_store_flash(&io)) return CARD_NOT_STAGED;
  // with no menu in the FPGA's flash, the slot keeps the card's: other cores are
  // loaded from the server until the flash is right again
  if(menu_updater()->kept->flash_missing && strncmp(key, "Menu ", 5))
    return CARD_NOT_STAGED;
  xSemaphoreTake(menu_stage_lock, portMAX_DELAY);
  if(sw_pending()) {
    xSemaphoreGive(menu_stage_lock);
    return CARD_REFUSED;
  }
  sw_request_t r = { .kind = SW_LOAD_STAGED, .must_answer = true, .size = size };
  snprintf(r.key, sizeof(r.key), "%s", key);
  snprintf(r.url, sizeof(r.url), "%s", url);
  bool written = false, staged = true;
  if(!cs_holds(&io, key, size)) {
    static FIL f;
    sdc_lock();
    FRESULT fr = f_open(&f, path, FA_OPEN_EXISTING | FA_READ);
    sdc_unlock();
    staged = fr == FR_OK;
    if(staged) {
      io.ctx = &f;
      io.read = menu_core_read;
      written = staged = cs_stage(&io, key, size);
      sdc_lock();
      f_close(&f);
      sdc_unlock();
    }
  }
  card_load_t result = CARD_NOT_STAGED;
  if(staged) {
    if(written && sw_legacy()) {
      staged_load.size = size;
      snprintf(staged_load.key, sizeof(staged_load.key), "%s", key);
      snprintf(staged_load.url, sizeof(staged_load.url), "%s", url);
      staged_load.magic = STAGED_LOAD;
      mcu_hw_reset();             // does not return; see staged_load
    }
    result = core_change(&r) ? CARD_ASKED : CARD_REFUSED;
  }
  xSemaphoreGive(menu_stage_lock);
  return result;
}
#endif

// What was launched last, kept so that "Restart" can launch it again. Forgotten
// when the menu starts, and when a core is loaded any other way.
#define LAST_LAUNCH "/sd/_last_launch.txt"

static void menu_forget_launch(void) {
  sdc_lock();
  f_unlink(LAST_LAUNCH);
  sdc_unlock();
}

static void menu_note_launch(const char *prefix, const char *payload) {
  static FIL f;
  UINT done;
  sdc_lock();
  if(f_open(&f, LAST_LAUNCH, FA_CREATE_ALWAYS | FA_WRITE) == FR_OK) {
    f_write(&f, prefix, strlen(prefix), &done);
    f_write(&f, "\n", 1, &done);
    f_write(&f, payload, strlen(payload), &done);
    f_close(&f);
  }
  sdc_unlock();
}

#ifdef ENABLE_CORE_STORE
#include "pico/platform/sections.h"
#endif

// ---- the menu itself -------------------------------------------------------
//
// The card's menu is the one used (kept up to date from the server like any
// core); the copy in the Tang's flash is the safety net, for no card, no copy,
// a copy that cannot be loaded or one that never spoke.
#ifdef ENABLE_CORE_STORE
static mu_t *menu_updater(void);
static bool menu_card_is_in_flash(void);
#define MENU_TRIAL "/sd/_menu_trial"    // which card menu is not yet heard from
// set when the card's menu is loaded, and kept over the restart that follows
static uint32_t __uninitialized_ram(menu_from_card);
#define MENU_FROM_CARD 0x4d454e55u
// set once running, and kept over restarts but not over a power cycle
static uint32_t __uninitialized_ram(menu_booted);
#define MENU_BOOTED 0x424f4f54u

// Loads the card's menu. False if there is none to be trusted (with restarts on
// every change it does not come back otherwise).
static bool menu_load_card_menu(void) {
  static char path[96], key[CS_KEY], tried[CS_KEY];
  static FIL f;
  uint32_t size = 0;
  bool on_card = false;
  UINT n = 0;
  static char url[SS_URL + 16];
  snprintf(url, sizeof(url), "%sloader.bin", server_url());
  if(sw_pending()) return true;
  // the card's copy at once, without waiting for the network: a newer one is
  // fetched afterwards (menu_refresh_step). Only a card without one asks here
  if((menu_core_on_card("Menu", url, path, sizeof(path), key, &size, &on_card, false) ||
      !on_card) &&
     (menu_core_on_card("Menu", url, path, sizeof(path), key, &size, &on_card, true) ||
      !on_card))
    return false;
  sdc_lock();
  if(f_open(&f, MENU_TRIAL, FA_OPEN_EXISTING | FA_READ) == FR_OK) {
    if(f_read(&f, tried, sizeof(tried) - 1, &n) != FR_OK) n = 0;
    f_close(&f);
  }
  tried[n] = 0;
  bool failed_before = n && !strcmp(tried, key);
  if(!failed_before && f_open(&f, MENU_TRIAL, FA_CREATE_ALWAYS | FA_WRITE) == FR_OK) {
    f_write(&f, key, strlen(key), &n);
    f_close(&f);
  }
  sdc_unlock();
  if(failed_before) return false;  // it was loaded and never spoke: keep to the flash
  boot_note("menu: loading the card's");
  menu_from_card = MENU_FROM_CARD;
  if(sw_legacy()) menu_note_load(MU_FROM_CARD, key);    // a load that restarts
  card_load_t result = menu_load_from_card(path, key, size, url);
  if(result == CARD_ASKED) return true;
  menu_from_card = 0;
  if(result == CARD_NOT_STAGED) return false;
  // another change came first: this menu has not been tried
  sdc_lock();
  f_unlink(MENU_TRIAL);
  sdc_unlock();
  return true;
}

// the card's menu has asked for something: it works
static void menu_card_menu_heard(void) {
  static bool noted;
  if(!noted) { noted = true; boot_note("menu: showing a list"); }
  if(menu_from_card != MENU_FROM_CARD) return;
  menu_from_card = 0;
  boot_note("menu: the card's is running");
  sdc_lock();
  f_unlink(MENU_TRIAL);
  sdc_unlock();
}
#endif

static void menu_go_home(void) {
  if(sw_pending()) return;
#ifdef ENABLE_CORE_STORE
  // the menu in the flash is the card's: it is started, and nothing loaded on top
  if(!menu_card_is_in_flash() && menu_load_card_menu()) return;
#endif
  sw_request_t r = { .kind = SW_LOAD_FLASH, .must_answer = true };
  snprintf(r.url, sizeof(r.url), "%sloader.bin", server_url());
  core_change(&r);
}

static const char *menu_launch_game(const char *prefix, const char *payload) {
  char system_name[40] = {0};
  const char *slash = strchr(prefix, '/');
  size_t sys_len = slash ? (size_t)(slash - prefix) : strlen(prefix);
  if(sys_len > sizeof(system_name) - 1) sys_len = sizeof(system_name) - 1;
  memcpy(system_name, prefix, sys_len);
  if(!system_name[0]) return "THE FILE IS NOT IN A SYSTEM'S FOLDER";
  if(sw_pending()) return NULL;   // another change came first

  // Each game gets a stable name derived from its catalogue path and stays in
  // /sd/library/: used from there if present, fetched otherwise. '/' in the
  // payload is flattened to '_'. Static buffers: only the launcher task.
  static char local_name[300], local_path[320], game_url[600];
  int ln = snprintf(local_name, sizeof(local_name), "library/%s_", system_name);
  for(size_t i = 0; payload[i] && ln > 0 && (size_t)ln < sizeof(local_name) - 1; i++)
    local_name[ln++] = (payload[i] == '/') ? '_' : payload[i];
  if(ln <= 0 || (size_t)ln >= sizeof(local_name) - 1 || ln - 8 > FF_MAX_LFN)
    return "THE NAME IS TOO LONG FOR THE CARD";
  local_name[ln] = 0;
  snprintf(local_path, sizeof(local_path), "/sd/%s", local_name);

  // "<name>.core" starts the system with nothing in its drives (its desktop)
  const char *ending = strrchr(payload, '.');
  bool core_only = ending && !strcasecmp(ending, ".core");

  bool have_local = core_only;
  sdc_lock();
  FIL lf;
  if(f_open(&lf, local_path, FA_OPEN_EXISTING | FA_READ) == FR_OK) {
    have_local = true;
    f_close(&lf);
  }
  sdc_unlock();

  // make sure there is a core to load before anything is downloaded or left
  // pending, as the upload never returns
  char core_url[SS_URL + 96];
  snprintf(core_url, sizeof(core_url), "%s%s/boot.core", server_url(), system_name);
#ifdef ENABLE_CORE_STORE
  static char core_path[96], core_key[CS_KEY];
  uint32_t core_size = 0;
  bool core_on_card = false;
  const char *trouble = menu_core_on_card(system_name, core_url, core_path,
      sizeof(core_path), core_key, &core_size, &core_on_card, true);
  if(trouble) return trouble;
#else
  void *precheck = NULL;
  uint32_t precheck_size = 0;
  if(!mcu_hw_http_get_open(core_url, &precheck, &precheck_size))
    return "CANNOT GET THIS SYSTEM FROM THE SERVER";
  mcu_hw_http_get_close(precheck);
#endif

  if(!have_local) {
    mcu_hw_download_progress = menu_game_progress;
    sdc_lock();
    f_mkdir("/sd/library"); // ignore result - FR_EXIST after the first game is expected
    sdc_unlock();
    snprintf(game_url, sizeof(game_url), "%s%s/%s", server_url(), prefix, payload);
    if(mcu_hw_http_download_to_file(game_url, local_path) != HTTP_DL_OK) {
      // why, if the server or the network said (kept before anything else asks)
      static char told[LP_MESSAGE_SIZE];
      const char *why = mcu_hw_http_error();
      snprintf(told, sizeof(told), "%s",
               why && why[0] ? why : "COULD NOT DOWNLOAD THE GAME");
      // a half written file would be taken as the game next time
      sdc_lock();
      f_unlink(local_path);
      sdc_unlock();
      mcu_hw_download_progress = NULL;
      return told;
    }
    mcu_hw_download_progress = NULL;
  }

  // a change asked for meanwhile wins: its drives must not get these files
  if(sw_pending()) return NULL;

  // nothing left over from an earlier launch
  menu_clear_pending();
  int slot = menu_game_slot(system_name, payload);
  // a Mac started from a hard disk has its floppy drives empty, or whatever
  // the settings remember in them would be tried first
  if(slot == 2 && !strcmp(system_name, "Mac") &&
     !(menu_write_pending(0, "-") && menu_write_pending(1, "-")))
    return "COULD NOT WRITE TO THE CARD";
  // cores with two floppy drives get both disks of a pair
  if(!core_only && slot == 0 &&
     (!strcmp(system_name, "Atari%20ST") || !strcmp(system_name, "Amiga%20500") ||
      !strcmp(system_name, "Apple%20II") || !strcmp(system_name, "Mac")))
    menu_add_second_disk(prefix, payload, local_name, sizeof(local_name));

  // a desktop starts with the floppies empty, whatever the settings remember
  if(core_only ? !(menu_write_pending(0, "-") && menu_write_pending(1, "-"))
               : !menu_write_pending(slot, local_name))
    return "COULD NOT WRITE TO THE CARD";
  // slot 1 of the NES core: this game's save file, or empty
  if(!core_only && !strcmp(system_name, "NES")) {
    static char save_name[300];
    if(!menu_nes_save(local_path, local_name, save_name, sizeof(save_name)))
      strcpy(save_name, "-");
    if(!menu_write_pending(1, save_name))
      return "COULD NOT WRITE TO THE CARD";
  }
  // the Game Boy core takes the cartridge's save file in drive 1
  if(!core_only && !strcmp(system_name, "Game%20Boy")) {
    static char save[300], pending[320];
    if(menu_gb_save(local_name, save, sizeof(save))) {
      snprintf(pending, sizeof(pending), "saves/%s", save);
      menu_write_pending(1, pending);
    } else
      menu_write_pending(1, "-");       // not some other game's save
  }
  // the Sega core: a cartridge in slot 0 or 2 with the other one empty,
  // whatever the settings remember, and this game's save file in slot 1
  if(!core_only && menu_sega_system(system_name)) {
    static char save[300];
    if(!menu_blank_save(local_name, save, sizeof(save), SMS_SAVE_BYTES))
      strcpy(save, "-");          // not some other game's save
    if(!menu_write_pending(slot == 2 ? 0 : 2, "-") || !menu_write_pending(1, save))
      return "COULD NOT WRITE TO THE CARD";
  }
  // the Mega Drive core: this game's save file in slot 1
  if(!core_only && !strcmp(system_name, "Mega%20Drive")) {
    static char save[300];
    if(!menu_blank_save(local_name, save, sizeof(save), MD_SAVE_BYTES))
      strcpy(save, "-");          // not some other game's save
    if(!menu_write_pending(1, save))
      return "COULD NOT WRITE TO THE CARD";
  }
  // 286 PC: a hard disk started from the menu is C: alone. The saved settings may
  // hold a second hard disk, possibly this same file, which two writers would spoil.
  if(!core_only && !strcmp(system_name, "PC%20286")) {
    const char *end = strrchr(payload, '.');
    if(end && (!strcasecmp(end, ".hdd") || !strcasecmp(end, ".vhd")) &&
       !menu_write_pending(1, "-"))
      return "COULD NOT WRITE TO THE CARD";
  }
  menu_note_launch(prefix, payload);
#ifdef ENABLE_CORE_STORE
  if(core_on_card &&
     menu_load_from_card(core_path, core_key, core_size, core_url) != CARD_NOT_STAGED)
    return NULL;
#endif
  sw_request_t r = { .kind = SW_LOAD_HTTP, .must_answer = true };
  snprintf(r.url, sizeof(r.url), "%s", core_url);
  // NULL: under way (with restarts on every change, this does not return)
  if(core_change(&r) || sw_pending()) return NULL;
  return "COULD NOT START IT";
}

// ---- loader_service.h on this machine ------------------------------------

// what last went wrong with the loader's file, for the note in its last sector
static struct { uint32_t sector; int write, step, result; unsigned count; } loader_trouble;

static bool loader_sector(uint32_t sector, uint8_t *buffer, bool write) {
  // Once the file is mounted, go straight to its sectors: writes through the
  // file system have been reported as failed here although the data arrived.
  char *mounted = sdc_get_image_name(0);
  int step = 0, result = 0;
  bool ok;
  if(mounted && !strcmp(mounted, LP_FILE)) {
    step = 1;
    ok = sdc_image_sector(0, sector, buffer, write);
  } else {
    FIL f;
    UINT done = 0;
    sdc_lock();
    step = 2;
    result = f_open(&f, "/sd/" LP_FILE, FA_OPEN_EXISTING | (write ? FA_WRITE : FA_READ));
    ok = result == FR_OK;
    if(ok) {
      step = 3;
      result = f_lseek(&f, (FSIZE_t)sector * 512);
      if(result == FR_OK) {
        step = 4;
        result = write ? f_write(&f, buffer, 512, &done) : f_read(&f, buffer, 512, &done);
      }
      ok = result == FR_OK && done == 512;
      int closed = f_close(&f);
      if(ok && closed != FR_OK) { step = 5; result = closed; ok = false; }
    }
    sdc_unlock();
  }
  if(!ok) {
    loader_trouble.sector = sector;
    loader_trouble.write = write;
    loader_trouble.step = step;
    loader_trouble.result = result;
    loader_trouble.count++;
  }
  return ok;
}
static bool loader_read(uint32_t sector, uint8_t *buffer) {
  return loader_sector(sector, buffer, false);
}
static bool loader_write(uint32_t sector, const uint8_t *buffer) {
  return loader_sector(sector, (uint8_t*)buffer, true);
}

// as the last request found it: 0 not yet tried, 1 answered, -1 did not
static int loader_server_state;
static TickType_t loader_failed_at;     // the server did not answer
static TickType_t loader_looked;        // when it was last looked for
static unsigned loader_noted = ~0u;     // trouble written down so far

// a list was answered from the card alone: ask for it again once the server answers
static bool loader_list_stale, loader_probing;

// one page of the server, in pieces; true if all of it came
static bool loader_server_fetch(const char *path, ls_data_t data, void *context) {
  static char url[700];
  snprintf(url, sizeof(url), "%s%s", server_url(), path);
  void *http = NULL;
  uint32_t size = 0, got = 0;
  if(!mcu_hw_network_up() || !mcu_hw_http_get_open(url, &http, &size)) return false;
  uint8_t chunk[128];
  while(got < size) {
    uint32_t left = size - got;
    int n = mcu_hw_http_get_read(http, chunk, left < sizeof(chunk) ? (int)left : (int)sizeof(chunk));
    if(n <= 0) break;
    data(context, chunk, n);
    got += (uint32_t)n;
  }
  mcu_hw_http_get_close(http);
  return size && got == size;
}

static bool loader_server_get(const char *path, ls_data_t data, void *context) {
  // after a failure, answer from the card for a while rather than waiting
  // for the network again at every folder
  if(loader_failed_at && xTaskGetTickCount() - loader_failed_at < pdMS_TO_TICKS(20000) &&
     !loader_probing) {
    loader_list_stale = true;
    return false;
  }
  // no waiting for the network (it may still be joining, or be away): what the
  // card holds is shown at once, and the list again when the server answers
  if(!mcu_hw_network_up()) {
    loader_list_stale = true;
    loader_server_state = -1;
    return false;
  }

  boot_note("server: asking");
  bool fetched = loader_server_fetch(path, data, context);
  const char *trouble = fetched ? "" : mcu_hw_http_error();
  boot_note(fetched ? "server: answered" : "server: %.35s", trouble);
  mcu_hw_network_settled();     // tried, whatever came of it
  if(fetched) {
    loader_failed_at = 0;
    loader_server_state = 1;
    return true;
  }
  loader_server_state = -1;
  loader_failed_at = xTaskGetTickCount();
  if(!loader_failed_at) loader_failed_at = 1;
  loader_list_stale = true;
  return false;
}

static void loader_discard(void *context, const uint8_t *data, int length) {
  (void)context; (void)data; (void)length;
}

// While a card-only list is on the screen, look for the server now and then.
// When it answers, drive A is put in again: the menu then asks for its list
// afresh.
static void loader_refresh_list(void) {
  // the moment the network is there the server is asked: no waiting out an
  // earlier failure, nor for the next turn
  static bool was_up;
  bool up = mcu_hw_network_up();
  if(up && !was_up) loader_looked = loader_failed_at = 0;
  was_up = up;
  if(!loader_list_stale || !ls_showing_list() || !up) return;
  if(loader_looked && xTaskGetTickCount() - loader_looked < pdMS_TO_TICKS(10000)) return;
  loader_looked = xTaskGetTickCount();
  loader_probing = true;
  bool answers = loader_server_get("", loader_discard, NULL);
  loader_probing = false;
  if(!answers) return;
  loader_list_stale = false;
  sdc_set_cwd(0, "/sd");
  sdc_image_open(0, LP_FILE);
}

static void loader_card_list(ls_item_t item, void *context) {
  static DIR dir;
  static FILINFO info;
  sdc_lock();
  if(f_opendir(&dir, "/sd/library") == FR_OK) {
    while(f_readdir(&dir, &info) == FR_OK && info.fname[0])
      if(!(info.fattrib & AM_DIR) && info.fsize)
        item(context, info.fname);
    f_closedir(&dir);
  }
  sdc_unlock();
}

// the card's copies of files a core wants in the flash live in /needs
static void loader_need_path(char *to, size_t size, const char *name) {
  snprintf(to, size, "/sd/needs/%s", name);
}

static void loader_need_list(ls_item_t item, void *context) {
  static DIR dir;
  static FILINFO info;
  sdc_lock();
  if(f_opendir(&dir, "/sd/needs") == FR_OK) {
    while(f_readdir(&dir, &info) == FR_OK && info.fname[0])
      if(!(info.fattrib & AM_DIR) && info.fsize)
        item(context, info.fname);
    f_closedir(&dir);
  }
  sdc_unlock();
}

static bool loader_need_fetch(const char *path, const char *name) {
  static char url[700], local[560];
  snprintf(url, sizeof(url), "%s%s", server_url(), path);
  loader_need_path(local, sizeof(local), name);
  sdc_lock();
  f_mkdir("/sd/needs"); // FR_EXIST after the first is expected
  sdc_unlock();
  return mcu_hw_http_download_to_file(url, local) == HTTP_DL_OK;
}

static int loader_need_read(const char *name, uint32_t offset, uint8_t *to, int length) {
  static char local[560];
  static FIL f;
  UINT done = 0;
  loader_need_path(local, sizeof(local), name);
  sdc_lock();
  bool ok = f_open(&f, local, FA_OPEN_EXISTING | FA_READ) == FR_OK;
  if(ok) {
    ok = f_lseek(&f, offset) == FR_OK && f_read(&f, to, (UINT)length, &done) == FR_OK;
    f_close(&f);
  }
  sdc_unlock();
  return ok ? (int)done : -1;
}

#ifdef ENABLE_CORE_STORE
// ---- the server's address and login (server_setup.h) -----------------------
#define SERVER_INI "/sd/server.ini"
// the owner's own certificate authority, for a server that signs for itself
#define SERVER_CA  "/sd/server_ca.pem"

static bool server_save(const char *text) {
  static FIL f;
  UINT done = 0;
  sdc_lock();
  bool ok = f_open(&f, SERVER_INI, FA_CREATE_ALWAYS | FA_WRITE) == FR_OK;
  if(ok) {
    // this card reports errors on closing although the file is written
    ok = f_write(&f, text, strlen(text), &done) == FR_OK && done == strlen(text);
    f_close(&f);
  }
  sdc_unlock();
  return ok;
}

static void server_apply(void) {
  mcu_hw_http_login(ss_url(), ss_user(), ss_password());
  loader_server_state = 0;      // not asked since
  loader_list_stale = true;     // the lists on show were another server's
}

static const char *server_test(void) {
  static char url[SS_URL + 32];
  void *http = NULL;
  uint32_t size = 0;
  if(!mcu_hw_network_up()) return "NOT CONNECTED TO A NETWORK";
  snprintf(url, sizeof(url), "%s%s", server_url(), HTTP_CATALOG_PATH);
  if(mcu_hw_http_get_open(url, &http, &size)) {
    mcu_hw_http_get_close(http);
    loader_server_state = 1;
    return NULL;
  }
  loader_server_state = -1;
  const char *why = mcu_hw_http_error();
  return why && why[0] ? why : "THE SERVER DOES NOT ANSWER";
}

static uint32_t server_now(void) { return xTaskGetTickCount() * portTICK_PERIOD_MS; }

// the whole of a small text file; false when there is none or it is larger
static bool server_read(const char *path, char *to, size_t size) {
  static FIL f;
  UINT n = 0;
  sdc_lock();
  bool ok = f_open(&f, path, FA_OPEN_EXISTING | FA_READ) == FR_OK;
  if(ok) {
    ok = f_size(&f) < size && f_read(&f, to, (UINT)size - 1, &n) == FR_OK;
    f_close(&f);
  }
  sdc_unlock();
  to[ok ? n : 0] = 0;
  return ok;
}

void menu_server_load(void) {
  static const ss_platform_t platform = { server_save, server_apply, server_test,
                                          server_now };
  static char settings[SS_FILE];
  ss_init(&platform, HTTP_CORE_SERVER);
  if(server_read(SERVER_INI, settings, sizeof(settings))) ss_load(settings);
  // kept in memory for as long as the software runs
  char *pem = pvPortMalloc(4096);
  if(pem) {
    mcu_hw_http_ca(server_read(SERVER_CA, pem, 4096) ? pem : NULL);
    vPortFree(pem);
  }
  server_apply();
}
#endif

// ---- the pages of the loader's settings ----------------------------------


static const char *loader_page(uint8_t page, uint8_t action, ls_line_t line,
                               void *context) {
  static char text[200];        // only the loader's task
#define SAY(...) do { snprintf(text, sizeof(text), __VA_ARGS__); \
    line(context, LP_LINE_TEXT, 0, text); } while(0)
  switch(page) {
  case LP_PAGE_BOARD: {         // the "Network" page
#ifdef ENABLE_CORE_STORE
    if(ss_page(line, context, action)) return "SERVER";
    if(mcu_hw_wifi_setup_page(line, context, action)) return "WI-FI";
#endif
#ifdef ENABLE_CORE_STORE
    if(mcu_hw_wifi_off()) SAY("DISCONNECTED");
    else
#endif
    if(mcu_hw_network_up()) {
      if(mcu_hw_wifi_name()[0]) SAY("CONNECTED TO %s", mcu_hw_wifi_name());
      else SAY("CONNECTED");
      if(network_was_connected) SAY("ADDRESS: %s", network_ipaddr);
    } else
      SAY("NOT CONNECTED TO A NETWORK");
    SAY(" ");
#ifdef ENABLE_CORE_STORE
    ws_choices(line, context);
    line(context, LP_LINE_ACTION, SS_OPEN, "SERVER SETTINGS");
#endif
    line(context, LP_LINE_ACTION, 1, "TEST THE SERVER");
    SAY(" ");
    SAY("SERVER: %s", server_url());
    // asked for, as waiting for a server that is not there takes a while
    if(action == 1) {
#ifdef ENABLE_CORE_STORE
      const char *why = server_test();
      SAY("%s", why ? why : "THE SERVER ANSWERS");
#else
      void *http = NULL;
      uint32_t size = 0;
      static char url[200];
      snprintf(url, sizeof(url), "%s%s", server_url(), HTTP_CATALOG_PATH);
      bool answers = mcu_hw_network_up() &&
        mcu_hw_http_get_open(url, &http, &size);
      if(answers) mcu_hw_http_get_close(http);
      loader_server_state = answers ? 1 : -1;
      SAY("%s", answers ? "THE SERVER ANSWERS" : "THE SERVER DOES NOT ANSWER");
#endif
    }
    return "NETWORK";
  }

  case LP_PAGE_BLUETOOTH:
#ifdef ENABLE_BLUETOOTH
    bluetooth_page(line, context, action);
#else
    SAY("BLUETOOTH IS NOT AVAILABLE.");
#endif
    return "BLUETOOTH";

  case LP_PAGE_LOG: {
    const char *log = NULL;
#ifdef JTAG_LOG_OSD_AVAILABLE
    log = gowin_get_jtag_log();
#endif
    if(!log || !log[0]) {
      SAY("NOTHING LOGGED SINCE THE LAST POWER ON.");
      return "LAST START";
    }
    // the end says how it went: keep the last lines
    int total = 0;
    for(const char *p = log; *p; p++) if(*p == '\n') total++;
    for(int skip = total - 24; skip > 0; skip--) {
      const char *end = strchr(log, '\n');
      if(!end) break;
      log = end + 1;
    }
    while(*log) {
      int n = (int)strcspn(log, "\r\n");
      if(n) SAY("%.*s", n, log);
      log += n;
      while(*log == '\r' || *log == '\n') log++;
    }
    return "LAST START";
  }

#ifdef ENABLE_CORE_STORE
  case LP_PAGE_ABOUT: {
    for(int i = 0; mu_about(menu_updater(), i, text, sizeof(text)); i++)
      line(context, LP_LINE_TEXT, 0, text);
    SAY("SOFTWARE BUILD %d", SOFTWARE_BUILD);
    SAY(" ");
    mcu_hw_about(line, context);
    static const char *const cards[] = { "UNKNOWN", "FAT12", "FAT16", "FAT32", "EXFAT" };
    int type = sdc_fs_type();
    SAY("SD CARD: %s", cards[type >= 0 && type <= 4 ? type : 0]);
#ifdef USE_USB_JTAG
    SAY("INTERNAL LINK: %s", tuh_ftdi_mounted() ? "OK" : "NOT FOUND");
#endif
    SAY("SOFTWARE BUILT %s %s", __DATE__, __TIME__);
#ifdef ENABLE_CORE_SWITCH
    for(int i = 0; session_report(i, text, sizeof(text)); i++)
      line(context, LP_LINE_TEXT, 0, text);
#endif
    SAY(" ");
    SAY("BASED ON THE MISTLE FPGA COMPANION");
    SAY("(C) THE MISTLE TEAM, GITHUB.COM/MISTLE-DEV");
    return "ABOUT";
  }
#endif

  case LP_PAGE_RELOAD:            // done by loader_page_done()
    SAY("LOADING THE MENU AFRESH...");
    return "RELOAD";

  case LP_PAGE_FIRMWARE:
    if(action == 1) {
      SAY("RESTARTING IN UPDATE MODE.");
      SAY("COPY THE NEW SOFTWARE FROM A COMPUTER,");
      SAY("OR SWITCH OFF AND ON TO CANCEL.");
    } else {
      SAY("THE SYSTEM CAN RESTART AS A USB DRIVE THAT");
      SAY("TAKES NEW SOFTWARE FROM A COMPUTER.");
      SAY("SWITCHING OFF AND ON LEAVES IT AS IT WAS.");
      SAY(" ");
      line(context, LP_LINE_HOLD, 1, "HOLD FIRE: RESTART IN UPDATE MODE");
    }
    return "BOOTSEL";
  }
#undef SAY
  return NULL;
}

static void loader_page_done(uint8_t page, uint8_t action) {
  if(page == LP_PAGE_RELOAD) {
    vTaskDelay(pdMS_TO_TICKS(700));     // time for the notice to be seen
    tang_loader_func();
  }
  if(page == LP_PAGE_FIRMWARE && action == 1) {
    vTaskDelay(pdMS_TO_TICKS(2000));    // time for the loader to show the page
    mcu_hw_reboot_bootsel();
  }
}

#ifdef ENABLE_CORE_STORE
static void loader_update(uint8_t action) {
  mu_answer(menu_updater(), action);
}
#endif

static void loader_status(ls_status_t *status) {
#ifdef ENABLE_CORE_STORE
  status->update = menu_update_offer;
#endif
  status->network = mcu_hw_network_up();
  // what the server said last means nothing once the network has gone: forgotten,
  // so that it is not claimed again after rejoining without having been asked
  if(!status->network && loader_server_state) {
    loader_server_state = 0;
    loader_list_stale = true;   // so that it is asked once the network is back
  }
  status->server = loader_server_state;
  if(network_was_connected)
    snprintf(status->address, sizeof(status->address), "%s", network_ipaddr);
  snprintf(status->name, sizeof(status->name), "%s", mcu_hw_wifi_name());
}

static void *loader_allocate(size_t size) { return pvPortMalloc(size); }
static void loader_release(void *memory) { vPortFree(memory); }

#ifdef MENU_MUSIC
static void music_folder_forget(void);

// the music folder's list of names is given back: a launch wants the memory
static const char *music_launch_game(const char *prefix, const char *payload) {
  music_folder_forget();
  return menu_launch_game(prefix, payload);
}
#endif

static const ls_platform_t loader_platform = {
  .read = loader_read,
  .write = loader_write,
  .server_get = loader_server_get,
  .card_list = loader_card_list,
#ifdef MENU_MUSIC
  .launch = music_launch_game,
#else
  .launch = menu_launch_game,
#endif
  .need_list = loader_need_list,
  .need_fetch = loader_need_fetch,
  .need_read = loader_need_read,
  .page = loader_page,
  .page_done = loader_page_done,
  .status = loader_status,
#ifdef ENABLE_CORE_STORE
  .update = loader_update,
#endif
  .allocate = loader_allocate,
  .release = loader_release,
};

#ifdef ENABLE_CORE_STORE
// ---- the menu in the FPGA's flash: the machine's side of menu_update.h ------

static const char *menu_url(const char *name, char *to, size_t size) {
  snprintf(to, size, "%s%s", server_url(), name);
  return to;
}
#define MENU_SUM     "/sd/cores/Menu.sum"     // the release's checksum file
#define MENU_HISTORY "/sd/_menu_update.dat"

// what has been read of the flash and which menu runs: kept over restarts
static mu_kept_t __uninitialized_ram(menu_kept);

static uint32_t menu_now_ms(__attribute__((unused)) void *c) {
  return (uint32_t)(xTaskGetTickCount() * portTICK_PERIOD_MS);
}

static int menu_ident(__attribute__((unused)) void *c, mu_ident_t *i) {
  return ls_ident(&loader_platform, &i->build, &i->crc, &i->head);
}

static int menu_mode(__attribute__((unused)) void *c) {
  return ls_update_mode(&loader_platform);
}

static bool menu_ready(__attribute__((unused)) void *c) {
  // the card's menu does not wait for the network (it joins later)
  return true;
}

// "TLSUM1 <size> <crc32, hex> <build>", written when the menu is released
// (loader/tools/release.py)
static void menu_read_sum(mu_card_t *card) {
  static FIL f;
  static char line[80];
  UINT n = 0;
  card->published = false;
  card->build = 0;
  sdc_lock();
  if(f_open(&f, MENU_SUM, FA_OPEN_EXISTING | FA_READ) == FR_OK) {
    if(f_read(&f, line, sizeof(line) - 1, &n) != FR_OK) n = 0;
    f_close(&f);
  }
  sdc_unlock();
  line[n] = 0;
  if(strncmp(line, "TLSUM1 ", 7)) return;
  char *at = line + 7, *end;
  unsigned long size = strtoul(at, &end, 10);
  if(end == at) return;
  unsigned long crc = strtoul(at = end, &end, 16);
  if(end == at) return;
  unsigned long build = strtoul(at = end, &end, 10);
  if(end == at || !build) return;
  card->published = size == card->size && (uint32_t)crc == card->crc;
  if(card->published) card->build = (uint32_t)build;
}

// the staged copy "key", summed from its bytes
static bool menu_staged_sum(const char *key, mu_card_t *card) {
  cs_io_t io = {0};
  static char held[CS_KEY];
  uint32_t size = 0;
  if(!mcu_hw_core_store_flash(&io) || !cs_peek(&io, held, &size) || strcmp(held, key))
    return false;
  memset(card, 0, sizeof(*card));
  snprintf(card->key, sizeof(card->key), "%s", key);
  card->size = size;
  card->crc = cs_crc32(0, cs_data(&io), size);
  return true;
}

static bool menu_staged(__attribute__((unused)) void *c, const char *key, mu_card_t *card) {
  if(!menu_staged_sum(key, card)) return false;
  menu_read_sum(card);
  return true;
}

static bool menu_file_sum(const char *path, uint32_t size, uint32_t *crc) {
  static FIL f;
  static uint8_t b[2048];
  UINT n = 0;
  uint32_t done = 0, sum = 0;
  sdc_lock();
  bool ok = f_open(&f, path, FA_OPEN_EXISTING | FA_READ) == FR_OK;
  sdc_unlock();
  if(!ok) return false;
  while(done < size) {
    sdc_lock();
    ok = f_read(&f, b, sizeof(b), &n) == FR_OK;
    sdc_unlock();
    if(!ok || !n) break;
    sum = cs_crc32(sum, b, n);
    done += n;
  }
  sdc_lock();
  f_close(&f);
  sdc_unlock();
  *crc = sum;
  return done == size;
}

// the card's menu, brought up to date with its checksum file
static bool menu_card(__attribute__((unused)) void *c, mu_card_t *card) {
  static char path[96], key[CS_KEY];
  // the last file summed: reading it again takes seconds
  static char summed[CS_KEY];
  static uint32_t summed_crc;
  uint32_t size = 0;
  bool on_card = false;
  char url[SS_URL + 16];
  if(menu_core_on_card("Menu", menu_url("loader.bin", url, sizeof(url)), path,
                       sizeof(path), key, &size, &on_card, false) || !on_card)
    return false;
  mu_card_t held;
  if(!strcmp(summed, key))
    ;
  else if(menu_staged_sum(key, &held)) {
    summed_crc = held.crc;
    strcpy(summed, key);
  } else if(menu_file_sum(path, size, &summed_crc))
    strcpy(summed, key);
  else
    return false;
  memset(card, 0, sizeof(*card));
  snprintf(card->key, sizeof(card->key), "%s", key);
  card->size = size;
  card->crc = summed_crc;
  menu_read_sum(card);
  // fetched only when the card has none for these bytes
  if(!card->published && mcu_hw_network_up() &&
     mcu_hw_http_download_to_file(menu_url("loader.sum", url, sizeof(url)),
                                  MENU_SUM) == HTTP_DL_OK)
    menu_read_sum(card);
  return true;
}

// Once per power on, after the server has first answered: a newer menu there is
// put on the card, with its checksum file, and used from the next start. The
// start itself does not wait for any of this
static void menu_refresh_step(void) {
  static bool done;
  static char path[96], key[CS_KEY], url[SS_URL + 16];
  if(done || loader_server_state != 1 || !ls_showing_list()) return;
  done = true;
  uint32_t size = 0;
  bool on_card = false;
  menu_core_on_card("Menu", menu_url("loader.bin", url, sizeof(url)), path,
                    sizeof(path), key, &size, &on_card, true);
  mcu_hw_http_download_to_file(menu_url("loader.sum", url, sizeof(url)), MENU_SUM);
  boot_note("menu: looked for a newer one");
}

static void menu_load_card(__attribute__((unused)) void *c) {
  menu_load_card_menu();
}

static bool menu_history_load(__attribute__((unused)) void *c, mu_history_t *h) {
  static FIL f;
  UINT n = 0;
  sdc_lock();
  bool ok = f_open(&f, MENU_HISTORY, FA_OPEN_EXISTING | FA_READ) == FR_OK;
  if(ok) {
    ok = f_read(&f, h, sizeof(*h), &n) == FR_OK && n == sizeof(*h);
    f_close(&f);
  }
  sdc_unlock();
  return ok;
}

static bool menu_history_save(__attribute__((unused)) void *c, const mu_history_t *h) {
  static FIL f;
  UINT n = 0;
  sdc_lock();
  bool ok = f_open(&f, MENU_HISTORY, FA_CREATE_ALWAYS | FA_WRITE) == FR_OK;
  if(ok) {
    ok = f_write(&f, h, sizeof(*h), &n) == FR_OK && n == sizeof(*h);
    f_close(&f);        // this card reports failure although done: read back
  }
  sdc_unlock();
  return ok;
}

static void menu_offer(__attribute__((unused)) void *c, int offer) {
  menu_update_offer = offer;
}

static bool menu_can_write(__attribute__((unused)) void *c) {
#ifdef MENU_NO_FLASH_WRITE
  return false;
#else
  return !sw_legacy();
#endif
}

static bool menu_write_flash(__attribute__((unused)) void *c, const mu_card_t *card,
                             uint32_t head) {
  cs_io_t io = {0};
  if(!mcu_hw_core_store_flash(&io)) return false;
  static sw_request_t r;
  xSemaphoreTake(menu_stage_lock, portMAX_DELAY);
  bool asked = false;
  // what is to be written stays in the slot: nothing is staged once a change is
  // under way
  if(!sw_pending() && cs_holds(&io, card->key, card->size)) {
    memset(&r, 0, sizeof(r));
    r.kind = SW_WRITE_MENU;
    r.must_answer = true;
    r.size = card->size;
    r.crc = card->crc;
    r.head = head;
    r.build = card->build;
    snprintf(r.key, sizeof(r.key), "%s", card->key);
    menu_url("loader.bin", r.url, sizeof(r.url));
    asked = core_change(&r);
  }
  xSemaphoreGive(menu_stage_lock);
  return asked;
}

static mu_t *menu_updater(void) {
  static const mu_platform_t machine = {
    .now_ms = menu_now_ms, .ident = menu_ident, .mode = menu_mode,
    .ready = menu_ready, .card_menu = menu_card, .staged_menu = menu_staged,
    .load_card = menu_load_card, .history_load = menu_history_load,
    .history_save = menu_history_save, .offer = menu_offer,
    .can_write = menu_can_write, .write = menu_write_flash };
  static mu_t mu;
  static bool ready;
  taskENTER_CRITICAL();
  if(!ready) {
    mu_init(&mu, &menu_kept, &machine);
    ready = true;
  }
  taskEXIT_CRITICAL();
  return &mu;
}

void menu_note_load(mu_source_t source, const char *key) {
  mu_loaded(menu_updater(), source, key);
}

void menu_note_flash_failed(void) {
  mu_flash_failed(menu_updater());
}

void menu_note_request(const sw_request_t *r, bool from_server) {
  mu_source_t source = MU_FROM_ELSEWHERE;
  if(!from_server && r->kind == SW_LOAD_FLASH) source = MU_FROM_FLASH;
  if(!from_server && r->kind == SW_LOAD_STAGED && !strncmp(r->key, "Menu ", 5))
    source = MU_FROM_CARD;
  menu_note_load(source, source == MU_FROM_CARD ? r->key : NULL);
}

void menu_flash_written(const sw_request_t *r, mf_result_t result) {
  mu_written(menu_updater(), r->crc, r->build, result);
}

// before going back to the menu: is the flash's, as last read, the card's?
static bool menu_card_is_in_flash(void) {
  static mu_card_t card;
  // nothing read this power on: no reason to look
  if(!menu_updater()->kept->flash_known || !menu_card(NULL, &card)) return false;
  return mu_flash_is(menu_updater(), card.crc);
}
#endif

// ---- a download to time, asked for on the command port ----------------------
// "DLTEST address": the file is fetched as a game would be, into a scratch file
// of its own on the card, for looking at over FTP (and removing)
#define DLTEST_FILE CARD_MOUNTPOINT "/library/_dltest.bin"
static char dltest_url[220];
static volatile bool dltest_wanted;

bool menu_download_test(const char *url) {
  if(dltest_wanted || !menu_loader_core() || (strncmp(url, "http://", 7) && strncmp(url, "https://", 8)) ||
     strlen(url) >= sizeof(dltest_url)) return false;
  strcpy(dltest_url, url);
  dltest_wanted = true;
  return true;
}

// as much card work as a launch's progress: once a percent, one sector of the
// loader's file written (here the answer that is there, unchanged)
static uint8_t dltest_sector[512];
static int dltest_percent;
static void dltest_progress(uint32_t done, uint32_t total) {
  int percent = total ? (int)((uint64_t)done * 100 / total) : 0;
  if(percent == dltest_percent) return;
  dltest_percent = percent;
  loader_write(LP_REPLY_SECTOR, dltest_sector);
}

#ifdef MENU_MUSIC
// ---- the menu core's table of tracks (music_table.h) --------------------------
// The menu core plays the music itself, from the card; it is told which tracks
// there are and where they lie. The loader's task looks after it; whatever else
// writes the music folder (FTP) says so before and after.
#define MUSIC_TABLE_EVERY pdMS_TO_TICKS(500)
static mt_t music_table;
static bool music_menu_here;

static void music_link_begin(void *context) {
  (void)context;
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_AUDIO);
}
static uint8_t music_link_xfer(void *context, uint8_t byte) {
  (void)context;
  return mcu_hw_spi_tx_u08(byte);
}
static void music_link_end(void *context) { (void)context; mcu_hw_spi_end(); }
static void music_link_delay(void *context, int ms) {
  (void)context;
  vTaskDelay(pdMS_TO_TICKS(ms));
}
static void music_card_lock(void *context) { (void)context; sdc_lock(); }
static void music_card_unlock(void *context) { (void)context; sdc_unlock(); }
static const mt_env_t music_link = { NULL, music_link_begin, music_link_xfer,
  music_link_end, music_link_delay, music_card_lock, music_card_unlock };

// every round of the loader's task. A core that is not the menu is sent nothing:
// the same SPI target means something else to some cores.
static void music_table_round(bool here) {
  static TickType_t looked;
  if(!music_lock) return;
  xSemaphoreTake(music_lock, portMAX_DELAY);
  music_menu_here = here;
  if(!here) mt_gone(&music_table);
  else if(xTaskGetTickCount() - looked >= MUSIC_TABLE_EVERY || music_table.changed) {
    looked = xTaskGetTickCount();
    mt_step(&music_table, &music_link);
  }
  xSemaphoreGive(music_lock);
}

// "path" in the music folder: the file's name, else NULL
static const char *music_file(const char *path) {
  size_t n = strlen(MT_FOLDER "/");
  if(strncasecmp(path, MT_FOLDER "/", n) || strchr(path + n, '/')) return NULL;
  return path + n;
}

// before a file is written, replaced or removed (not with the card locked)
void menu_music_card_changing(const char *path) {
  const char *name = music_file(path);
  if(!name || !music_lock) return;
  bool entered = sw_enter();            // never during a change of core
  xSemaphoreTake(music_lock, portMAX_DELAY);
  mt_writing(&music_table, &music_link, name,
             entered && music_menu_here && menu_loader_core());
  xSemaphoreGive(music_lock);
  if(entered) sw_leave();
}

void menu_music_card_changed(const char *path) {
  const char *name = music_file(path);
  if(!name || !music_lock) return;
  xSemaphoreTake(music_lock, portMAX_DELAY);
  mt_written(&music_table, name);
  xSemaphoreGive(music_lock);
}

// ---- the music folder (music_sync.h) -----------------------------------------
// One file at a time, only while the menu is showing a list and has asked for
// nothing for a while. A download is given up as soon as the menu asks for
// something, and taken again later.
#define MUSIC_AFTER pdMS_TO_TICKS(10000)        // after the menu's last request
#define MUSIC_AGAIN pdMS_TO_TICKS(600000)       // after a run with failures
// task memory that must be free: for the list of names (held to the end of a
// run), and afterwards for each file
#define MUSIC_LIST_MEMORY  (24 * 1024)
#define MUSIC_FETCH_MEMORY (10 * 1024)
static ms_t music_files;
static TickType_t music_asked_at, music_next_at, music_looked_at, music_done_at;
static uint8_t music_sequence;
static bool music_cut;

// not through loader_server_get: a server without a music folder is no reason
// to answer the menu from the card
static bool music_names(void *context, void (*name)(void *to, const char *name), void *to) {
  (void)context;
  static const ls_platform_t folder = { .server_get = loader_server_fetch };
  return ls_server_names(&folder, "_music/", name, to);
}

static bool music_url(void *context, char *to, size_t size, const char *name) {
  (void)context;
  static char part[3 * MUSIC_NAME];
  if(!ls_url_part(part, sizeof(part), name)) return false;
  int n = snprintf(to, size, "%s_music/%s", server_url(), part);
  return n > 0 && (size_t)n < size;
}

static void music_mkdir(void *context, const char *path) {
  (void)context;
  sdc_lock();
  f_mkdir(path);        // FR_EXIST after the first is expected
  sdc_unlock();
}

// the fetching so far, for the report
static struct {
  uint32_t files, bytes, ms, given_up;
  uint32_t us, idle_us;         // the first core, while fetching
  uint32_t asked_us, asked_idle;
} music_fetched;
static music_pace_t music_pace;

static uint32_t music_ms(void) { return (uint32_t)(xTaskGetTickCount() * portTICK_PERIOD_MS); }

// asked before each piece is read from the network: gives up for the menu's
// requests, and holds the download to its pace (music_pace.h)
static bool music_cancel(void) {
  for(;;) {
    TickType_t now = xTaskGetTickCount();
    if(!music_cut && now - music_looked_at >= pdMS_TO_TICKS(200)) {
      music_looked_at = now;
      music_cut = ls_request_waiting(&loader_platform) || sw_pending();
    }
    if(music_cut) return true;
    uint32_t wait = music_pace_wait(&music_pace, music_ms());
    if(!wait) return false;
    if(wait > MUSIC_PACE_AGAIN) wait = MUSIC_PACE_AGAIN;
    vTaskDelay(pdMS_TO_TICKS(wait));
  }
}

static void music_taken(int bytes) {
  music_pace_took(&music_pace, (uint32_t)bytes);
  music_fetched.bytes += (uint32_t)bytes;
}

static bool music_download(void *context, const char *url, const char *path) {
  (void)context;
  menu_music_card_changing(path);
  music_cut = false;
  music_looked_at = xTaskGetTickCount();
  uint32_t began = music_ms(), us = time_us_32();
  uint32_t idle = (uint32_t)ulTaskGetIdleRunTimeCounter();
  music_pace_start(&music_pace, began);
  mcu_hw_download_cancel = music_cancel;
  mcu_hw_download_taken = music_taken;
  mcu_hw_download_background = true;
  http_download_result_t got = mcu_hw_http_download_to_file(url, path);
  mcu_hw_download_background = false;
  mcu_hw_download_taken = NULL;
  mcu_hw_download_cancel = NULL;
  menu_music_card_changed(path);
  music_fetched.idle_us += (uint32_t)ulTaskGetIdleRunTimeCounter() - idle;
  music_fetched.us += time_us_32() - us;
  music_fetched.ms += music_ms() - began;
  if(got == HTTP_DL_OK) music_fetched.files++;
  else if(music_cut) music_fetched.given_up++;
  return got == HTTP_DL_OK;
}

static bool music_cut_short(void *context) { (void)context; return music_cut; }
static bool music_look(void *context, const char *url, uint32_t *size, char date[CC_DATE]) {
  (void)context;
  return mcu_hw_network_up() && mcu_hw_http_head(url, size, date);
}

bool menu_music_report(int index, char *line, int bytes) {
  if(index == 0) {
    if(music_lock) xSemaphoreTake(music_lock, portMAX_DELAY);
    mt_report(&music_table, line, bytes);
    if(music_lock) xSemaphoreGive(music_lock);
    return true;
  }
  if(index != 1) return false;
  uint32_t us = time_us_32(), idle = (uint32_t)ulTaskGetIdleRunTimeCounter();
  uint32_t span = us - music_fetched.asked_us;
  unsigned since = span ? 100 - (unsigned)((uint64_t)(idle - music_fetched.asked_idle) * 100 / span) : 0;
  unsigned fetching = music_fetched.us ?
    100 - (unsigned)((uint64_t)music_fetched.idle_us * 100 / music_fetched.us) : 0;
  music_fetched.asked_us = us;
  music_fetched.asked_idle = idle;
  snprintf(line, (size_t)bytes, "music fetching: %lu files, %lu bytes in %lu ms, %lu given up "
           "for the menu. first core busy %u%% while fetching, %u%% since the last report. "
           "task memory free %u (least %u)\n", (unsigned long)music_fetched.files,
           (unsigned long)music_fetched.bytes, (unsigned long)music_fetched.ms,
           (unsigned long)music_fetched.given_up, fetching, since,
           (unsigned)xPortGetFreeHeapSize(), (unsigned)xPortGetMinimumEverFreeHeapSize());
  return true;
}

static void *music_alloc(size_t n) { return pvPortMalloc(n); }
static void music_free(void *p) { vPortFree(p); }

static const cc_env_t music_card = { NULL, cc_read, cc_write, cc_remove, cc_size,
                                     music_look, music_download };
static const ms_env_t music_env = { NULL, &music_card, music_names, music_url,
                                    music_mkdir, music_cut_short, music_alloc,
                                    music_free };

static void music_folder_forget(void) { music_sync_forget(&music_files, &music_env); }

static void music_folder_step(void) {
  TickType_t now = xTaskGetTickCount();
  if(ls_sequence() != music_sequence) {
    music_sequence = ls_sequence();
    music_asked_at = now;
  }
  if(now - music_asked_at < MUSIC_AFTER || (int32_t)(now - music_next_at) < 0) return;
  if(loader_server_state != 1 || !mcu_hw_network_up() || !ls_showing_list() ||
     ls_request_waiting(&loader_platform)) return;
#ifdef ENABLE_CORE_STORE
  if(menu_update_offer) return;         // the menu has something of its own to do
#endif
  if(xPortGetFreeHeapSize() < (music_files.listed ? MUSIC_FETCH_MEMORY : MUSIC_LIST_MEMORY))
    return;
  if(music_files.done) {
    if(!music_files.failed || now - music_done_at < MUSIC_AGAIN) return;
    memset(&music_files, 0, sizeof(music_files));
  }
  uint32_t wait = music_sync_step(&music_files, &music_env);
  music_next_at = xTaskGetTickCount() + pdMS_TO_TICKS(wait);
  if(!wait) {
    music_done_at = xTaskGetTickCount();
    debugf("music: folder: %u files, %u fetched, %u not had", music_files.files,
           music_files.fetched, music_files.failed);
  }
}
#endif

// one round of the loader's task, holding the core session
// The moment there is a network, the time (HTTPS needs it): asked of the server,
// which answers at once, whatever is on the screen
static void menu_clock_step(void) {
  static bool was_up;
  bool up = mcu_hw_network_up();
  if(up && !was_up)
    boot_note(mcu_hw_http_clock(server_url()) ? "time: known" : "time: not from the server");
  was_up = up;
}

static void loader_work(void) {
  menu_clock_step();
#ifdef MCU_HW_SPI_FAST
  mcu_hw_spi_menu(menu_loader_core());
#endif
  char *drive0 = sdc_get_image_name(0);
#ifdef MENU_MUSIC
  music_table_round(menu_loader_core() && drive0 && !strcmp(drive0, LP_FILE));
  if(!menu_loader_core()) music_folder_forget();
#endif
  if(!menu_loader_core() || !drive0 || strcmp(drive0, LP_FILE)) return;
#ifdef ENABLE_CORE_STORE
  if(menu_booted != MENU_BOOTED) {
    menu_booted = MENU_BOOTED;      // first, so that it can only happen once
    menu_from_card = 0;
  }
#endif
  ls_poll(&loader_platform);
  if(sw_pending()) return;
#ifdef ENABLE_CORE_STORE
  if(ls_showing_list()) menu_card_menu_heard();
  // the card's menu, and the one in the flash (menu_update.h)
  mu_step(menu_updater(), ls_showing_list());
  if(sw_pending()) return;
#endif
  loader_refresh_list();
#ifdef ENABLE_CORE_STORE
  menu_refresh_step();
  if(sw_pending()) return;
#endif
#ifdef MENU_MUSIC
  music_folder_step();
  if(sw_pending()) return;
#endif
  if(dltest_wanted) {
    sdc_lock();
    f_mkdir(CARD_MOUNTPOINT "/library");
    sdc_unlock();
    dltest_percent = -1;
    mcu_hw_download_progress =
      loader_read(LP_REPLY_SECTOR, dltest_sector) ? dltest_progress : NULL;
    mcu_hw_http_download_to_file(dltest_url, DLTEST_FILE);
    mcu_hw_download_progress = NULL;
    dltest_wanted = false;
  }
  // the last sector of the file keeps a note of trouble with the card, for
  // looking at from outside (there is no other log)
  unsigned seen = sdc_write_failures + loader_trouble.count;
  if(seen != loader_noted) {          // written once at each start too
    static uint8_t note[512];
    memset(note, 0, sizeof(note));
    int n = snprintf((char*)note, sizeof(note),
             "card type %d; card writes failed %u, recovered %u; loader file: %u failures, "
             "last sector %lu %s step %d result %d",
             sdc_fs_type(), sdc_write_failures, sdc_write_recovered, loader_trouble.count,
             (unsigned long)loader_trouble.sector,
             loader_trouble.write ? "write" : "read",
             loader_trouble.step, loader_trouble.result);
#ifdef ENABLE_CORE_SWITCH
    char line[64];
    for(int i = 0; session_report(i, line, sizeof(line)); i++)
      if(n > 0 && n < (int)sizeof(note))
        n += snprintf((char*)note + n, sizeof(note) - n, "; %s", line);
#else
    (void)n;
#endif
    if(loader_write(LP_FILE_SECTORS - 1, note))
      loader_noted = seen;
  }
}

// answers the loader core while it is the one running
static void loader_task(__attribute__((unused)) void *params) {
  for(;;) {
    vTaskDelay(pdMS_TO_TICKS(100));
    if(!sw_enter()) continue;
    loader_work();
    sw_leave();
  }
}
#endif // HTTP_CORE_MENU_AVAILABLE

// the usb core file selector
static char *core_exts[] = { "fs", "bin", NULL };

#if MAX_CORES < 2
#error "Setup at least 2 cores in config.h"
#endif

// The System menu: the way back to the loader, loading a core by hand, and
// putting things right. Settings belong in the loader (its <SETTINGS>).

#ifdef DIRECT_SDC_SUPPORTED
static const config_fsel_t sdc_core_fsel = {
  .index = MAX_DRIVES+MAX_IMAGES+1,
  .label = "Core from SD Card",
  .def = "/sd/core.bin",
  .ext = (char**)core_exts
};
#endif

static const config_fsel_t usb_core_fsel = {
  .index = MAX_DRIVES+MAX_IMAGES+0,
  .label = "Core from USB",
  .def = "/usb/core.bin",
  .ext = (char**)core_exts
};

// ---- "Load Core": from the server, the card or a USB stick ----
// (each list is written from its end, as the entries point to the next)

static const config_menu_entry_t load_menu_usb = {
  .type = CONFIG_MENU_ENTRY_FILESELECTOR,
  .fsel = (config_fsel_t*)&usb_core_fsel
};
#define LOAD_FIRST_USB (config_menu_entry_t*)&load_menu_usb

#ifdef DIRECT_SDC_SUPPORTED
static const config_menu_entry_t load_menu_sdc = {
  .type = CONFIG_MENU_ENTRY_FILESELECTOR,
  .fsel = (config_fsel_t*)&sdc_core_fsel,
  .next = LOAD_FIRST_USB
};
#define LOAD_FIRST_SDC (config_menu_entry_t*)&load_menu_sdc
#else
#define LOAD_FIRST_SDC LOAD_FIRST_USB
#endif

#ifdef HTTP_CORE_MENU_AVAILABLE
static const config_menu_entry_t load_menu_http = {
  .type = CONFIG_MENU_ENTRY_MENU,
  .menu = (config_menu_t*)&http_core_submenu,
  .next = LOAD_FIRST_SDC
};
#define LOAD_FIRST (config_menu_entry_t*)&load_menu_http
#else
#define LOAD_FIRST LOAD_FIRST_SDC
#endif

static const config_menu_t load_menu = {
  .label = "Load Core",
  .entries = LOAD_FIRST
};

// ---- "Restart": the same core again, with what was put in it ----

#ifdef HTTP_CORE_MENU_AVAILABLE
static void restart_func(void) {
  if(menu_loader_core()) {
    tang_loader_func();
    return;
  }
  static char text[1200];
  static FIL f;
  UINT n = 0;
  sdc_lock();
  if(f_open(&f, LAST_LAUNCH, FA_OPEN_EXISTING | FA_READ) == FR_OK) {
    if(f_read(&f, text, sizeof(text) - 1, &n) != FR_OK) n = 0;
    f_close(&f);
  }
  sdc_unlock();
  text[n] = 0;
  char *payload = strchr(text, '\n');
  if(payload) {
    *payload++ = 0;
    menu_draw_dialog("Restart", "Restarting...");
    vTaskDelay(pdMS_TO_TICKS(1500));    // the core may be writing its save
    const char *why = menu_launch_game(text, payload);
    if(why) menu_draw_dialog("Restart", why);
    return;
  }
  // a core loaded by hand: reset the machine, as it does when it starts
  sys_run_action_by_name("init");
  sys_run_action_by_name("ready");
  menu_timer_enable(false);
  osd_enable(OSD_INVISIBLE);
}
static const config_action_command_t restart_exec = { .code = CONFIG_ACTION_COMMAND_EXEC, .exec = restart_func };
static const config_action_t restart_action = { .name = "restart", .commands = (config_action_command_t*)&restart_exec };
static const config_button_t restart_btn = { .label = "Restart", .action = (config_action_t*)&restart_action };
#endif

// ---- "Troubleshooting": loading a bare core, the log, update mode, about ----

static const config_menu_entry_t trouble_menu_about = {
  .type = CONFIG_MENU_ENTRY_BUTTON,
  .button = (config_button_t*)&about_btn
};
#define TROUBLE_FIRST_ABOUT (config_menu_entry_t*)&trouble_menu_about

#ifdef BOOTSEL_MENU_AVAILABLE
static const config_menu_entry_t trouble_menu_bootsel = {
  .type = CONFIG_MENU_ENTRY_BUTTON,
  .button = (config_button_t*)&bootsel_btn,
  .next = TROUBLE_FIRST_ABOUT
};
#define TROUBLE_FIRST_BOOTSEL (config_menu_entry_t*)&trouble_menu_bootsel
#else
#define TROUBLE_FIRST_BOOTSEL TROUBLE_FIRST_ABOUT
#endif

#ifdef JTAG_LOG_OSD_AVAILABLE
static const config_menu_entry_t trouble_menu_jtaglog = {
  .type = CONFIG_MENU_ENTRY_BUTTON,
  .button = (config_button_t*)&jtaglog_btn,
  .next = TROUBLE_FIRST_BOOTSEL
};
#define TROUBLE_FIRST_JTAGLOG (config_menu_entry_t*)&trouble_menu_jtaglog
#else
#define TROUBLE_FIRST_JTAGLOG TROUBLE_FIRST_BOOTSEL
#endif

static const config_menu_entry_t trouble_menu_load = {
  .type = CONFIG_MENU_ENTRY_MENU,
  .menu = (config_menu_t*)&load_menu,
  .next = TROUBLE_FIRST_JTAGLOG
};

static const config_menu_t trouble_menu = {
  .label = "Troubleshooting",
  .entries = (config_menu_entry_t*)&trouble_menu_load
};

// ---- the first level ----

static const config_menu_entry_t system_menu_trouble = {
  .type = CONFIG_MENU_ENTRY_MENU,
  .menu = (config_menu_t*)&trouble_menu
};

#ifdef HTTP_CORE_MENU_AVAILABLE
static const config_menu_entry_t system_menu_restart = {
  .type = CONFIG_MENU_ENTRY_BUTTON,
  .button = (config_button_t*)&restart_btn,
  .next = (config_menu_entry_t*)&system_menu_trouble
};
static const config_menu_entry_t system_menu_tang_loader = {
  .type = CONFIG_MENU_ENTRY_BUTTON,
  .button = (config_button_t*)&tang_loader_btn,
  .next = (config_menu_entry_t*)&system_menu_restart
};
#endif

// the main system menu
static const config_menu_t system_menu_main = {
  .label = "System",
#ifdef HTTP_CORE_MENU_AVAILABLE
  .entries = (config_menu_entry_t*)&system_menu_tang_loader
#else
  .entries = (config_menu_entry_t*)&system_menu_trouble
#endif
};

#ifdef ENABLE_CORE_SWITCH
// The end of a core session: nothing of this core's menu
// stays. Called with no other task at work in it, and the old core still there.
void menu_session_close(void) {
  if(menu_key_repeat_timer) xTimerStop(menu_key_repeat_timer, portMAX_DELAY);
  if(menu_timer_handle) xTimerStop(menu_timer_handle, portMAX_DELAY);
  if(dialog_disappear_timer) xTimerStop(dialog_disappear_timer, portMAX_DELAY);
  if(menu_button_timer) xTimerStop(menu_button_timer, portMAX_DELAY);
  menu_key_last_event = -1;
  menu_button_last_event = 0;
  menu_joystick_before = 0;
  dialog_opened_osd = false;
  if(menu_queue) xQueueReset(menu_queue);
  osd_enable(OSD_INVISIBLE);

  while(menu_state) {
    menu_state_t *prev = menu_state->prev;
    vPortFree(menu_state);
    menu_state = prev;
  }
  while(variables) {
    menu_variable_t *next = variables->next;
    vPortFree(variables);
    variables = next;
  }
  memset(&fsel_state, 0, sizeof(fsel_state));
  fs_scroll_cur = -1;

  http_core_catalog_free();
  http_core_submenu.entries = (config_menu_entry_t*)&http_core_error_entry;

  mcu_hw_download_progress = NULL;
  loader_server_state = 0;
  loader_failed_at = loader_looked = 0;
  loader_list_stale = loader_probing = false;
  loader_noted = ~0u;
  ws_reset();
}
#endif
