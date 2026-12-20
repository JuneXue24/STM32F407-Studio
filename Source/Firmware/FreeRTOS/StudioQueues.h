#pragma once
/* FreeRTOS-Kernel V11.1.0, single core. These hooks expand inside queue.c.
 * Build StudioQueues.c once, and recompile queue.c with this config. */
#ifndef __ASSEMBLER__
#include <stdint.h>
#include <stddef.h>
#if defined(traceQUEUE_CREATE) || defined(traceQUEUE_DELETE) || defined(traceQUEUE_SEND) || \
    defined(traceQUEUE_RECEIVE) || defined(traceBLOCKING_ON_QUEUE_SEND) || \
    defined(traceBLOCKING_ON_QUEUE_RECEIVE) || defined(traceQUEUE_SEND_FAILED) || \
    defined(traceQUEUE_RECEIVE_FAILED) || defined(traceQUEUE_PEEK) || defined(traceQUEUE_PEEK_FAILED) || \
    defined(traceQUEUE_SEND_FROM_ISR) || defined(traceQUEUE_SEND_FROM_ISR_FAILED) || \
    defined(traceQUEUE_RECEIVE_FROM_ISR) || defined(traceQUEUE_RECEIVE_FROM_ISR_FAILED) || \
    defined(traceQUEUE_PEEK_FROM_ISR) || defined(traceQUEUE_PEEK_FROM_ISR_FAILED)
#error "Merge existing queue hooks before enabling StudioQueues."
#endif
#ifdef __cplusplus
extern "C" {
#endif
void studioQueueCreate(void *q, void *storage, uint32_t length, uint32_t width,
                       const uint32_t *layout);
void studioQueueDelete(void *q);
enum { studioByte = 1, studioPointer = 2 };
void studioQueueKind(void *q, unsigned kind);
void studioQueueISR(void *q, unsigned op, uint32_t level);
void studioQueueName(void *q, const char *name);
void studioQueueEvent(void *q, unsigned op, const void *data, uint32_t level);
#ifdef __cplusplus
}
#endif
#define QOFF(field) offsetof(Queue_t, field)
#define traceQUEUE_CREATE(q) do { \
    if (ucQueueType == queueQUEUE_TYPE_BASE && (q)->uxItemSize) { \
        static const uint32_t layout[] = { sizeof(Queue_t), QOFF(pcHead), QOFF(pcWriteTo), \
            QOFF(u.xQueue.pcReadFrom), QOFF(uxMessagesWaiting), QOFF(uxLength), QOFF(uxItemSize), \
            QOFF(xTasksWaitingToSend), QOFF(xTasksWaitingToReceive), \
            offsetof(List_t, uxNumberOfItems), QOFF(u.xQueue.pcTail) }; \
        studioQueueCreate(q, (q)->pcHead, (q)->uxLength, (q)->uxItemSize, layout); \
    } \
} while (0)
#define traceQUEUE_DELETE(q) studioQueueDelete(q)
/* SEND runs before the copy. RECEIVE runs after copying but before decrement.
 * Never interpret a semaphore's union as message storage. */
#define STUDIO_Q_EVENT(q,op,bytes) do { if ((q)->uxItemSize) \
    studioQueueEvent((q), (op), (bytes), (q)->uxMessagesWaiting); } while (0)
#define traceQUEUE_SEND(q) STUDIO_Q_EVENT(q, xCopyPosition == queueOVERWRITE ? 8 : \
    (xCopyPosition == queueSEND_TO_FRONT ? 7 : 1), pvItemToQueue)
#define traceQUEUE_RECEIVE(q) STUDIO_Q_EVENT(q, 2, (q)->u.xQueue.pcReadFrom)
#define traceBLOCKING_ON_QUEUE_SEND(q) STUDIO_Q_EVENT(q, 3, pvItemToQueue)
#define traceBLOCKING_ON_QUEUE_RECEIVE(q) STUDIO_Q_EVENT(q, 4, NULL)
#define traceQUEUE_SEND_FAILED(q) STUDIO_Q_EVENT(q, 5, pvItemToQueue)
#define traceQUEUE_RECEIVE_FAILED(q) STUDIO_Q_EVENT(q, 6, NULL)
#define traceQUEUE_PEEK(q) STUDIO_Q_EVENT(q, 9, (q)->u.xQueue.pcReadFrom)
#define traceQUEUE_PEEK_FAILED(q) STUDIO_Q_EVENT(q, 10, NULL)
/* ISR 钩子在复制前执行，不能把旧读指针指向的数据当作本次消息。 */
#define STUDIO_ISR_EVENT(q,op) do { if ((q)->uxItemSize) \
    studioQueueISR((q), (op), (q)->uxMessagesWaiting); } while (0)
#define traceQUEUE_SEND_FROM_ISR(q) STUDIO_ISR_EVENT(q, 11)
#define traceQUEUE_SEND_FROM_ISR_FAILED(q) STUDIO_ISR_EVENT(q, 12)
#define traceQUEUE_RECEIVE_FROM_ISR(q) STUDIO_ISR_EVENT(q, 13)
#define traceQUEUE_RECEIVE_FROM_ISR_FAILED(q) STUDIO_ISR_EVENT(q, 14)
#define traceQUEUE_PEEK_FROM_ISR(q) STUDIO_ISR_EVENT(q, 15)
#define traceQUEUE_PEEK_FROM_ISR_FAILED(q) STUDIO_ISR_EVENT(q, 16)
#endif
