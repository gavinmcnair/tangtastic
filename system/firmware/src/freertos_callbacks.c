/* Required whenever configSUPPORT_STATIC_ALLOCATION is 1 and
 * configKERNEL_PROVIDED_STATIC_MEMORY is left at its default of 0
 * (FreeRTOSConfig.h) - the kernel then expects the application to
 * supply the idle and timer tasks' own static memory, rather than
 * providing its own built-in implementation. This is FreeRTOS's own
 * standard, documented pattern for this (see task.h/timers.h's
 * vApplicationGetIdleTaskMemory/vApplicationGetTimerTaskMemory
 * doc comments) - not project-specific logic.
 */
#include "FreeRTOS.h"
#include "task.h"
#include "timers.h"

void vApplicationGetIdleTaskMemory(StaticTask_t **ppxIdleTaskTCBBuffer,
                                    StackType_t **ppxIdleTaskStackBuffer,
                                    configSTACK_DEPTH_TYPE *puxIdleTaskStackSize) {
  static StaticTask_t xIdleTaskTCB;
  static StackType_t uxIdleTaskStack[configMINIMAL_STACK_SIZE];

  *ppxIdleTaskTCBBuffer = &xIdleTaskTCB;
  *ppxIdleTaskStackBuffer = &uxIdleTaskStack[0];
  *puxIdleTaskStackSize = configMINIMAL_STACK_SIZE;
}

void vApplicationGetTimerTaskMemory(StaticTask_t **ppxTimerTaskTCBBuffer,
                                     StackType_t **ppxTimerTaskStackBuffer,
                                     configSTACK_DEPTH_TYPE *puxTimerTaskStackSize) {
  static StaticTask_t xTimerTaskTCB;
  static StackType_t uxTimerTaskStack[configTIMER_TASK_STACK_DEPTH];

  *ppxTimerTaskTCBBuffer = &xTimerTaskTCB;
  *ppxTimerTaskStackBuffer = &uxTimerTaskStack[0];
  *puxTimerTaskStackSize = configTIMER_TASK_STACK_DEPTH;
}
