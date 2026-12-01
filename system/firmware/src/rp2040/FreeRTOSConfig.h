/*
 * FreeRTOS
 * Copyright (C) 2020 Amazon.com, Inc. or its affiliates.  All Rights Reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy of
 * this software and associated documentation files (the "Software"), to deal in
 * the Software without restriction, including without limitation the rights to
 * use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
 * the Software, and to permit persons to whom the Software is furnished to do so,
 * subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
 * FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
 * COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
 * IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
 * CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
 *
 * https://www.FreeRTOS.org
 * https://github.com/FreeRTOS
 *
 * 1 tab == 4 spaces!
 */

#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H

/*-----------------------------------------------------------
 * Application specific definitions.
 *
 * These definitions should be adjusted for your particular hardware and
 * application requirements.
 *
 * THESE PARAMETERS ARE DESCRIBED WITHIN THE 'CONFIGURATION' SECTION OF THE
 * FreeRTOS API DOCUMENTATION AVAILABLE ON THE FreeRTOS.org WEB SITE.
 *
 * See http://www.freertos.org/a00110.html
 *----------------------------------------------------------*/

/* Scheduler Related */
#define configUSE_PREEMPTION                    1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION 0
#define configUSE_TICKLESS_IDLE                 0   //DeepSleep?
#define configUSE_IDLE_HOOK                     0
#define configUSE_TICK_HOOK                     0
#define configCPU_CLOCK_HZ                      SystemCoreClock
#define configTICK_RATE_HZ                      ( ( TickType_t ) 1000 )
// #define portTICK_RATE_MS                        ( ( TickType_t ) 1000 / configTICK_RATE_HZ )
#define configMAX_PRIORITIES                    32
#define configMINIMAL_STACK_SIZE                ( configSTACK_DEPTH_TYPE ) 256
#define configMAX_TASK_NAME_LEN                 20
#define configUSE_16_BIT_TICKS                  0
// #define configTICK_TYPE_WIDTH_IN_BITS           TICK_TYPE_WIDTH_32_BITS
#define configIDLE_SHOULD_YIELD                 1

/* Synchronization Related */
//#define configUSE_TASK_NOTIFICATIONS            1
//#define configTASK_NOTIFICATION_ARRAY_ENTRIES   4
#define configUSE_MUTEXES                       1
#define configUSE_RECURSIVE_MUTEXES             1
#define configUSE_APPLICATION_TASK_TAG          0
#define configUSE_COUNTING_SEMAPHORES           1
#define configQUEUE_REGISTRY_SIZE               8
#define configUSE_QUEUE_SETS                    1
#define configUSE_TIME_SLICING                  1   // 0 prevents PIO USB from working
#define configUSE_NEWLIB_REENTRANT              0   // Necessary if any floating point printfs are used!
// todo need this for lwip FreeRTOS sys_arch to compile
#define configENABLE_BACKWARD_COMPATIBILITY     1
#define configNUM_THREAD_LOCAL_STORAGE_POINTERS 5

#if PICO_RP2350
#define configENABLE_FPU                        1
#define configENABLE_MPU                        0
#define configENABLE_TRUSTZONE                  0
#define configRUN_FREERTOS_SECURE_ONLY          1
#define configMAX_SYSCALL_INTERRUPT_PRIORITY    16u
#endif

/* System */
#define configSTACK_DEPTH_TYPE                  uint32_t
#define configMESSAGE_BUFFER_LENGTH_TYPE        size_t

/* Memory allocation related definitions. */
// #define configKERNEL_PROVIDED_STATIC_MEMORY     1
#define configSUPPORT_STATIC_ALLOCATION         1
#define configSUPPORT_DYNAMIC_ALLOCATION        1
// Real hardware finding: amiga_menu_func() ("Back to Launcher") hit
// "FAILED: out of memory" even after cutting its own allocations
// down to ~9KB (records+bitmap) - traced to this: the build report
// showed only 289224 of 512KB RAM statically claimed (code+data+bss,
// including this very heap array), confirmed against the actual
// RP2350 linker script (RAM region is 0x00080000 = 524288 bytes
// exactly) - meaning roughly 235KB of real, physical RAM was simply
// never claimed by anything, heap or otherwise. The "TODO: use more
// ram on rp2350" comment already here agrees this was known to be
// conservative. Raised RP2350's heap from 112KB to 256KB - adds
// 144KB of real headroom (more than enough for every allocation this
// session's own N4/N5/N6 work does, which tops out around 10KB at
// once) while still leaving ~85KB of RAM entirely untouched as
// margin for stacks and anything else. Not touching the non-RP2350
// branch - no evidence tonight's problem applies there, and no
// hardware to verify a change there against.
#ifdef ENABLE_BLUETOOTH
// reserve a little more ram outside freertos for bluetooth
#if PICO_RP2350
// 2026-11-28: was 256 KB; 12 KB went to the network's receive buffers
// (lwipopts.h), so the C library's heap, the rest of RAM, stays as it was
// 2026-12-01: 244 to 236 KB. Writing the menu into the flash added a 4 KB buffer,
// the C heap fell to 2.8 KB and the board hung at start; build.sh now checks it
// 2026-12-01: 236 to 224 KB, for Bluetooth Low Energy's fixed buffers
#define configTOTAL_HEAP_SIZE                   (224*1024)
#else
#define configTOTAL_HEAP_SIZE                   (102*1024)
#endif
#else
#if PICO_RP2350
#define configTOTAL_HEAP_SIZE                   (256*1024)
#else
#define configTOTAL_HEAP_SIZE                   (112*1024)
#endif
#endif
#define configAPPLICATION_ALLOCATED_HEAP        0

/* Hook function related definitions. */
// 2: checked at every task change (vApplicationStackOverflowHook, mcu_hw.c)
#define configCHECK_FOR_STACK_OVERFLOW          2
#define configUSE_MALLOC_FAILED_HOOK            0
#define configUSE_DAEMON_TASK_STARTUP_HOOK      0

/* Run time and task stats gathering related definitions. */
// the idle task's share of the time, for DLSTATS (menu.c): a count in us
#define configGENERATE_RUN_TIME_STATS           1
#define portCONFIGURE_TIMER_FOR_RUN_TIME_STATS()
#ifndef __ASSEMBLER__
extern unsigned long mcu_hw_run_time_us(void);  // mcu_hw.c
#endif
#define portGET_RUN_TIME_COUNTER_VALUE()        mcu_hw_run_time_us()
// 1: DLSTATS lists how much of each task's stack has never been used
#define configUSE_TRACE_FACILITY                1
#define configUSE_STATS_FORMATTING_FUNCTIONS    0

/* Co-routine related definitions. */
#define configUSE_CO_ROUTINES                   0
#define configMAX_CO_ROUTINE_PRIORITIES         1

/* Software timer related definitions. */
#define configUSE_TIMERS                        1
#define configTIMER_TASK_PRIORITY               ( configMAX_PRIORITIES - 1 )
#define configTIMER_QUEUE_LENGTH                10
#define configTIMER_TASK_STACK_DEPTH            1024

// Single Core
#define configNUMBER_OF_CORES          	        1
#define configNUM_CORES 	                configNUMBER_OF_CORES
#define configTICK_CORE                         0
#define configRUN_MULTIPLE_PRIORITIES           0
#define configUSE_CORE_AFFINITY                 ((configNUMBER_OF_CORES>1)?1:0)
#define configUSE_PASSIVE_IDLE_HOOK             0
#define portSUPPORT_SMP                         1

/* RP2040 specific */
#define configSUPPORT_PICO_SYNC_INTEROP         1
#define configSUPPORT_PICO_TIME_INTEROP         1

#include <assert.h>
/* Define to trap errors during development. */
#define configASSERT(x)                         assert(x)

/* Set the following definitions to 1 to include the API function, or zero
to exclude the API function. */
#define INCLUDE_vTaskPrioritySet                1
#define INCLUDE_uxTaskPriorityGet               1
#define INCLUDE_vTaskDelete                     1
#define INCLUDE_vTaskSuspend                    1
#define INCLUDE_xResumeFromISR                  0
#define INCLUDE_vTaskDelayUntil                 0
#define INCLUDE_vTaskDelay                      1
#define INCLUDE_xTaskGetSchedulerState          0
#define INCLUDE_xTaskGetCurrentTaskHandle       1
#define INCLUDE_uxTaskGetStackHighWaterMark     1
#define INCLUDE_xTaskGetIdleTaskHandle          1
#define INCLUDE_eTaskGetState                   0
#define INCLUDE_xEventGroupSetBitFromISR        0
#define INCLUDE_xTimerPendFunctionCall          1
#define INCLUDE_xTaskAbortDelay                 0
#define INCLUDE_xTaskGetHandle                  0
#define INCLUDE_xTaskResumeFromISR              0
#define INCLUDE_xQueueGetMutexHolder            0
#define INCLUDE_xSemaphoreGetMutexHolder        1

#endif /* FREERTOS_CONFIG_H */

