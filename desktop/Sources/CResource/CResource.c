#include "CResource.h"
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <sys/proc_info.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <net/route.h>
#include <mach/mach_time.h>
#include <mach/kern_return.h>

static bool same_identity(const EGProcessIdentity *a, const EGProcessIdentity *b) {
    return a->pid == b->pid && a->uid == b->uid &&
        a->start_seconds == b->start_seconds &&
        a->start_microseconds == b->start_microseconds &&
        strncmp(a->executable_path, b->executable_path,
               sizeof(a->executable_path)) == 0;
}

static EGResourceStatus read_identity(pid_t pid, EGProcessIdentity *output) {
    struct proc_bsdinfo bsd = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) != (int)sizeof(bsd))
        return EG_RESOURCE_UNAVAILABLE;
    if (bsd.pbi_pid != (uint32_t)pid || bsd.pbi_start_tvsec == 0 ||
        bsd.pbi_start_tvusec >= 1000000 || (bsd.pbi_flags & PROC_FLAG_INEXIT))
        return EG_RESOURCE_UNAVAILABLE;
    if (bsd.pbi_uid != getuid() || bsd.pbi_ruid != getuid())
        return EG_RESOURCE_WRONG_OWNER;

    EGProcessIdentity identity = {0};
    identity.pid = pid;
    identity.uid = bsd.pbi_uid;
    identity.start_seconds = bsd.pbi_start_tvsec;
    identity.start_microseconds = bsd.pbi_start_tvusec;
    int length = proc_pidpath(pid, identity.executable_path, sizeof(identity.executable_path));
    if (length <= 0 || (size_t)length >= sizeof(identity.executable_path) ||
        identity.executable_path[0] != '/' ||
        strnlen(identity.executable_path, sizeof(identity.executable_path)) != (size_t)length)
        return EG_RESOURCE_UNAVAILABLE;
    *output = identity;
    return EG_RESOURCE_OK;
}

EGResourceStatus eg_read_process(pid_t pid, const EGProcessIdentity *expected,
                                EGProcessSnapshot *output) {
    if (!output) return EG_RESOURCE_INVALID_ARGUMENT;
    memset(output, 0, sizeof(*output));
    if (pid <= 1) return EG_RESOURCE_INVALID_ARGUMENT;
    EGProcessSnapshot snapshot = {0};
    EGResourceStatus status = read_identity(pid, &snapshot.identity);
    if (status != EG_RESOURCE_OK) return status;
    if (expected && !same_identity(expected, &snapshot.identity))
        return EG_RESOURCE_IDENTITY_CHANGED;

    struct proc_taskinfo task = {0};
    if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, sizeof(task)) != (int)sizeof(task))
        return EG_RESOURCE_UNAVAILABLE;

    // Bracket the metrics with owner/start-time/path checks. PID reuse, exit and
    // exec during the reads invalidate the sample rather than mixing processes.
    EGProcessIdentity after = {0};
    status = read_identity(pid, &after);
    if (status != EG_RESOURCE_OK) return status;
    if (!same_identity(&snapshot.identity, &after)) return EG_RESOURCE_IDENTITY_CHANGED;
    // libproc exposes TASK_ABSOLUTETIME_INFO CPU ticks. They are not
    // nanoseconds on Apple silicon; use the platform timebase on every arch.
    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) != KERN_SUCCESS || !timebase.numer || !timebase.denom)
        return EG_RESOURCE_UNAVAILABLE;
    __uint128_t user_ns = (__uint128_t)task.pti_total_user * timebase.numer / timebase.denom;
    __uint128_t system_ns = (__uint128_t)task.pti_total_system * timebase.numer / timebase.denom;
    if (user_ns > UINT64_MAX || system_ns > UINT64_MAX) return EG_RESOURCE_UNAVAILABLE;
    snapshot.user_nanoseconds = (uint64_t)user_ns;
    snapshot.system_nanoseconds = (uint64_t)system_ns;
    snapshot.resident_bytes = task.pti_resident_size;
    *output = snapshot;
    return EG_RESOURCE_OK;
}

static bool physical_name(const char *name) {
    if (name[0] != 'e' || name[1] != 'n' || name[2] == '\0') return false;
    for (size_t i = 2; name[i]; i++) if (name[i] < '0' || name[i] > '9') return false;
    return true;
}

EGResourceStatus eg_read_network(EGNetworkInterface *output, size_t capacity, size_t *count) {
    if (!output || !count || capacity == 0) return EG_RESOURCE_INVALID_ARGUMENT;
    *count = 0;
    int mib[] = {CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0};
    void *buffer = NULL;
    size_t size = 0;
    // The interface list can grow between the sizing and data sysctls.
    for (int attempt = 0; attempt < 3; attempt++) {
        if (sysctl(mib, 6, NULL, &size, NULL, 0) < 0 || size == 0 || size > 16 * 1024 * 1024)
            return EG_RESOURCE_UNAVAILABLE;
        buffer = malloc(size);
        if (!buffer) return EG_RESOURCE_UNAVAILABLE;
        if (sysctl(mib, 6, buffer, &size, NULL, 0) == 0) break;
        int error = errno;
        free(buffer); buffer = NULL;
        if (error != ENOMEM) return EG_RESOURCE_UNAVAILABLE;
    }
    if (!buffer) return EG_RESOURCE_UNAVAILABLE;

    EGResourceStatus status = EG_RESOURCE_OK;
    size_t found = 0;
    for (size_t offset = 0; offset < size;) {
        // memcpy avoids assuming alignment of variable-length routing records.
        struct { uint16_t length; uint8_t version; uint8_t type; } header;
        if (size - offset < sizeof(header)) { status = EG_RESOURCE_UNAVAILABLE; break; }
        memcpy(&header, (char *)buffer + offset, sizeof(header));
        if (header.length < sizeof(header) || header.length > size - offset ||
            header.version != RTM_VERSION) { status = EG_RESOURCE_UNAVAILABLE; break; }
        if (header.type == RTM_IFINFO2) {
            struct if_msghdr2 message;
            if (header.length < sizeof(message)) { status = EG_RESOURCE_UNAVAILABLE; break; }
            memcpy(&message, (char *)buffer + offset, sizeof(message));
            char name[IFNAMSIZ] = {0};
            if (!if_indextoname(message.ifm_index, name)) { status = EG_RESOURCE_UNAVAILABLE; break; }
            if (physical_name(name) && !(message.ifm_flags & IFF_LOOPBACK)) {
                if (found >= capacity) { status = EG_RESOURCE_BUFFER_TOO_SMALL; break; }
                EGNetworkInterface interface = {0};
                interface.index = message.ifm_index;
                memcpy(interface.name, name, sizeof(name));
                interface.received_bytes = message.ifm_data.ifi_ibytes;
                interface.sent_bytes = message.ifm_data.ifi_obytes;
                output[found++] = interface;
            }
        }
        offset += header.length;
    }
    free(buffer);
    // A machine without matching interfaces has unavailable counters, not zero.
    if (status == EG_RESOURCE_OK && found == 0) status = EG_RESOURCE_UNAVAILABLE;
    if (status == EG_RESOURCE_OK) *count = found;
    return status;
}
