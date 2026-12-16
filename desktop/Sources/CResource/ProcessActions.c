#include "CResource.h"
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <string.h>
#include <unistd.h>
#include <sys/proc.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <mach/mach_time.h>

uint64_t eg_continuous_nanoseconds(void) {
    mach_timebase_info_data_t base;
    if (mach_timebase_info(&base) != 0 || !base.denom) return 0;
    return (uint64_t)((__uint128_t)mach_continuous_time() * base.numer / base.denom);
}

static EGResourceStatus validate(const EGProcessIdentity *expected) {
    if (!expected || expected->pid <= 1 || expected->pid == getpid())
        return EG_RESOURCE_INVALID_ARGUMENT;
    EGProcessSnapshot snapshot;
    return eg_read_process(expected->pid, expected, &snapshot);
}

EGResourceStatus eg_process_stopped(const EGProcessIdentity *expected, int32_t *stopped) {
    if (!stopped) return EG_RESOURCE_INVALID_ARGUMENT;
    *stopped = 0;
    EGResourceStatus status = validate(expected);
    if (status != EG_RESOURCE_OK) return status;
    struct proc_bsdinfo bsd = {0};
    if (proc_pidinfo(expected->pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) != sizeof(bsd))
        return EG_RESOURCE_UNAVAILABLE;
    status = validate(expected);
    if (status == EG_RESOURCE_OK) *stopped = bsd.pbi_status == SSTOP;
    return status;
}

EGResourceStatus eg_lower_priority(const EGProcessIdentity *expected,
                                  int32_t *before, int32_t *after, int32_t *error) {
    if (!before || !after || !error) return EG_RESOURCE_INVALID_ARGUMENT;
    *before = 0; *after = 0; *error = 0;
    int32_t stopped;
    EGResourceStatus status = eg_process_stopped(expected, &stopped);
    if (status != EG_RESOURCE_OK) return status;
    if (stopped) return EG_RESOURCE_ALREADY_STOPPED;
    errno = 0;
    int value = getpriority(PRIO_PROCESS, (id_t)expected->pid);
    if (errno) { *error = errno; return EG_RESOURCE_SYSTEM_ERROR; }
    *before = value;
    status = validate(expected);
    if (status != EG_RESOURCE_OK) return status;
    // Never increase priority for a process already nicer than the requested 10.
    if (value < 10 && setpriority(PRIO_PROCESS, (id_t)expected->pid, 10) != 0) {
        *error = errno; return EG_RESOURCE_SYSTEM_ERROR;
    }
    status = validate(expected);
    if (status != EG_RESOURCE_OK) return status;
    errno = 0;
    *after = getpriority(PRIO_PROCESS, (id_t)expected->pid);
    if (errno) { *error = errno; return EG_RESOURCE_SYSTEM_ERROR; }
    return *after >= 10 ? EG_RESOURCE_OK : EG_RESOURCE_UNAVAILABLE;
}

static EGResourceStatus guarded_signal(const EGProcessIdentity *expected, int signal_number) {
    EGResourceStatus status = validate(expected);
    if (status != EG_RESOURCE_OK) return status;
    return kill(expected->pid, signal_number) == 0 ? EG_RESOURCE_OK : EG_RESOURCE_SYSTEM_ERROR;
}

EGResourceStatus eg_resume_process(const EGProcessIdentity *expected) {
    return guarded_signal(expected, SIGCONT);
}

static volatile sig_atomic_t interrupted = 0;
static void request_resume(int signal_number) { (void)signal_number; interrupted = 1; }

// No unbounded protocol read. POLLHUP/EOF is controller loss even if another
// process accidentally retains an input descriptor; identity checks also run.
static bool receive(int fd, void *bytes, size_t size, uint64_t deadline) {
    size_t offset = 0;
    while (offset < size && !interrupted && eg_continuous_nanoseconds() < deadline) {
        struct pollfd item = { .fd = fd, .events = POLLIN };
        int ready = poll(&item, 1, 50);
        if (ready < 0) { if (errno == EINTR) continue; return false; }
        if (!ready) continue;
        if (!(item.revents & POLLIN)) return false;
        ssize_t count = read(fd, (char *)bytes + offset, size - offset);
        if (count <= 0) { if (count < 0 && errno == EINTR) continue; return false; }
        offset += (size_t)count;
    }
    return offset == size;
}

static bool report(int fd, char code) {
    ssize_t count;
    do { count = write(fd, &code, 1); } while (count < 0 && errno == EINTR && !interrupted);
    return count == 1;
}

int eg_watchdog_main(int input, int output) {
    interrupted = 0;
    signal(SIGPIPE, SIG_IGN);
    struct sigaction handler = {0};
    handler.sa_handler = request_resume;
    sigemptyset(&handler.sa_mask);
    sigaction(SIGTERM, &handler, NULL);
    sigaction(SIGINT, &handler, NULL);
    sigaction(SIGHUP, &handler, NULL);
    EGWatchdogRequest request = {0};
    uint64_t handshake = eg_continuous_nanoseconds() + 2000000000ULL;
    if (!receive(input, &request, sizeof(request), handshake) ||
        request.duration_milliseconds < 1 || request.duration_milliseconds > 1800000 ||
        request.controller.pid != getppid() || request.target.pid == request.controller.pid ||
        validate(&request.controller) != EG_RESOURCE_OK) return 2;
    int32_t stopped;
    if (eg_process_stopped(&request.target, &stopped) != EG_RESOURCE_OK || stopped) return 2;
    if (!report(output, 'R')) return 2;
    char arm = 0;
    if (!receive(input, &arm, 1, handshake) || arm != 'A' ||
        validate(&request.controller) != EG_RESOURCE_OK || interrupted) return 2;
    if (eg_process_stopped(&request.target, &stopped) != EG_RESOURCE_OK || stopped) return 2;
    uint64_t deadline = eg_continuous_nanoseconds() +
        (uint64_t)request.duration_milliseconds * 1000000ULL;
    if (!report(output, 'A') || interrupted || eg_continuous_nanoseconds() >= deadline) return 2;
    if (guarded_signal(&request.target, SIGSTOP) != EG_RESOURCE_OK) { report(output, 'E'); return 2; }
    bool delivered = report(output, 'S');
    while (delivered && !interrupted && eg_continuous_nanoseconds() < deadline &&
           validate(&request.controller) == EG_RESOURCE_OK) {
        struct pollfd item = { .fd = input, .events = POLLIN };
        int ready = poll(&item, 1, 50);
        if (ready > 0 || (ready < 0 && errno != EINTR)) break;
    }
    // Retry transient inspection errors briefly, always against the same identity.
    EGResourceStatus resumed = EG_RESOURCE_UNAVAILABLE;
    for (int attempt = 0; attempt < 20; attempt++) {
        resumed = eg_resume_process(&request.target);
        if (resumed == EG_RESOURCE_OK || resumed == EG_RESOURCE_IDENTITY_CHANGED ||
            resumed == EG_RESOURCE_WRONG_OWNER) break;
        usleep(50000);
    }
    report(output, resumed == EG_RESOURCE_OK ? 'C' : 'E');
    return resumed == EG_RESOURCE_OK ? 0 : 1;
}
