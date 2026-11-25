#ifndef ECOGUARD_CRESOURCE_H
#define ECOGUARD_CRESOURCE_H

#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>
#include <libproc.h>
#include <net/if.h>

// Read-only APIs. Failure never supplies a usable observation; no signals,
// priority changes, task ports, elevated privileges or process-tree traversal.
typedef enum {
    EG_RESOURCE_OK = 0,
    EG_RESOURCE_INVALID_ARGUMENT = 1,
    EG_RESOURCE_UNAVAILABLE = 2,
    EG_RESOURCE_WRONG_OWNER = 3,
    EG_RESOURCE_IDENTITY_CHANGED = 4,
    EG_RESOURCE_BUFFER_TOO_SMALL = 5
} EGResourceStatus;

typedef struct {
    int32_t pid;
    uint32_t uid;
    uint64_t start_seconds;
    uint64_t start_microseconds;
    char executable_path[PROC_PIDPATHINFO_MAXSIZE];
} EGProcessIdentity;

typedef struct {
    EGProcessIdentity identity;
    uint64_t user_nanoseconds;
    uint64_t system_nanoseconds;
    uint64_t resident_bytes;
} EGProcessSnapshot;

typedef struct {
    uint32_t index;
    char name[IFNAMSIZ];
    uint64_t received_bytes;
    uint64_t sent_bytes;
} EGNetworkInterface;

EGResourceStatus eg_read_process(pid_t pid, const EGProcessIdentity *expected,
                                EGProcessSnapshot *output);
// Uses 64-bit routing statistics. Includes non-loopback en<number> interfaces,
// even when down, so link-state changes cannot silently change the totals.
EGResourceStatus eg_read_network(EGNetworkInterface *output, size_t capacity,
                                size_t *count);

#endif
