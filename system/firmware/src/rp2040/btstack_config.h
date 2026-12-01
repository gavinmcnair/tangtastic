#ifndef _BTSTACK_CONFIG_H
#define _BTSTACK_CONFIG_H

// BTstack features that can be enabled
#define ENABLE_LOG_ERROR
// #define ENABLE_LOG_INFO
// #define ENABLE_LOG_DEBUG
#define ENABLE_PRINTF_HEXDUMP

// BTstack configuration. buffers, sizes, ...
#define HCI_INCOMING_PRE_BUFFER_SIZE 8   // long GATT reads need 6
#define HCI_OUTGOING_PRE_BUFFER_SIZE 4
#define HCI_ACL_CHUNK_SIZE_ALIGNMENT 4

#define NVM_NUM_LINK_KEYS 16

// Low Energy, as the host of pads that use it (Xbox, Stadia): HID over GATT
#define ENABLE_LE_CENTRAL
#define ENABLE_LE_PERIPHERAL        // for the few things a pad asks us
#define ENABLE_LE_SECURE_CONNECTIONS
#define ENABLE_MICRO_ECC_FOR_LE_SECURE_CONNECTIONS
#define MAX_NR_GATT_CLIENTS     4
#define MAX_NR_HIDS_HOSTS       4
#define MAX_NR_SM_LOOKUP_ENTRIES 3
#define MAX_NR_WHITELIST_ENTRIES 1
#define MAX_NR_LE_DEVICE_DB_ENTRIES 16
#define NVM_NUM_DEVICE_DB_ENTRIES   16

#define MAX_NR_HCI_CONNECTIONS 4
#define MAX_NR_HID_HOST_CONNECTIONS 4

#define MAX_NR_L2CAP_SERVICES  4
#define MAX_NR_L2CAP_CHANNELS  10  // two a device, and one for its description

#define HCI_ACL_CHUNK_SIZE_ALIGNMENT 4
#define HCI_ACL_PAYLOAD_SIZE (1691 + 4)

// We don't give btstack a malloc, so use a fixed-size ATT DB.
#define MAX_ATT_DB_SIZE 128
// room for what a pad asks us, which is little: by default every connection holds
// a whole packet (1.7 KB each)
#define ATT_REQUEST_BUFFER_SIZE 64

#endif // _BTSTACK_CONFIG_H
