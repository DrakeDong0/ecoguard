// Measures the real release watchdog's one-minute timeout on a disposable child.
// Usage: watchdog-timing FIXTURE_EXECUTABLE WATCHDOG_EXECUTABLE
// Build from the repository root with the two CResource .c files and its include path.
#include "CResource.h"
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

static pid_t worker_pid = -1, watchdog_pid = -1;
static EGProcessIdentity worker_identity;
static bool identity_known = false;
static int command_fd = -1;

static void cleanup(void) {
    if (command_fd >= 0) { close(command_fd); command_fd = -1; }
    if (watchdog_pid > 0) {
        kill(watchdog_pid, SIGTERM);
        waitpid(watchdog_pid, NULL, 0);
        watchdog_pid = -1;
    }
    if (worker_pid > 0) {
        if (identity_known) eg_resume_process(&worker_identity);
        kill(worker_pid, SIGCONT);
        kill(worker_pid, SIGTERM);
        waitpid(worker_pid, NULL, 0);
        worker_pid = -1;
    }
}

static void fail(const char *message) {
    fprintf(stderr, "%s (errno %d)\n", message, errno);
    exit(1);
}

static void expect(int fd, char code) {
    struct pollfd item = {.fd = fd, .events = POLLIN};
    char received = 0;
    if (poll(&item, 1, 3000) <= 0 || read(fd, &received, 1) != 1 || received != code)
        fail("Watchdog protocol failure");
}

static bool stopped(void) {
    int32_t value = 0;
    if (eg_process_stopped(&worker_identity, &value) != EG_RESOURCE_OK)
        fail("Could not inspect the disposable worker");
    return value != 0;
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    atexit(cleanup);
    worker_pid = fork();
    if (worker_pid < 0) fail("Worker fork failed");
    if (worker_pid == 0) { execl(argv[1], argv[1], (char *)NULL); _exit(2); }
    // Allow exec to finish before binding identity to its final executable.
    usleep(200000);
    EGProcessSnapshot before, controller, during, after;
    if (eg_read_process(worker_pid, NULL, &before) != EG_RESOURCE_OK ||
        eg_read_process(getpid(), NULL, &controller) != EG_RESOURCE_OK)
        fail("Initial identity read failed");
    worker_identity = before.identity;
    identity_known = true;
    if (stopped()) fail("Disposable worker was already stopped");
    int command[2], response[2];
    if (pipe(command) || pipe(response)) fail("Pipe creation failed");
    watchdog_pid = fork();
    if (watchdog_pid < 0) fail("Watchdog fork failed");
    if (watchdog_pid == 0) {
        dup2(command[0], STDIN_FILENO); dup2(response[1], STDOUT_FILENO);
        close(command[0]); close(command[1]); close(response[0]); close(response[1]);
        execl(argv[2], argv[2], (char *)NULL); _exit(2);
    }
    close(command[0]); close(response[1]); command_fd = command[1];
    EGWatchdogRequest request = {.target = worker_identity,
        .controller = controller.identity, .duration_milliseconds = 60000};
    if (write(command_fd, &request, sizeof(request)) != sizeof(request)) fail("Request write failed");
    expect(response[0], 'R');
    const uint64_t armed_at = eg_continuous_nanoseconds();
    if (write(command_fd, "A", 1) != 1) fail("Arm write failed");
    expect(response[0], 'A'); expect(response[0], 'S');
    if (!stopped()) fail("Worker did not stop");
    const uint64_t stop_observed = eg_continuous_nanoseconds();
    if (eg_read_process(worker_pid, &worker_identity, &during) != EG_RESOURCE_OK)
        fail("Paused sample failed");
    const uint64_t deadline = stop_observed + 65000000000ULL;
    uint64_t last_stopped = stop_observed, resume_observed = 0;
    while (eg_continuous_nanoseconds() < deadline) {
        if (!stopped()) { resume_observed = eg_continuous_nanoseconds(); break; }
        last_stopped = eg_continuous_nanoseconds();
        usleep(10000);
    }
    if (!resume_observed) fail("Worker did not resume by the observation deadline");
    expect(response[0], 'C'); close(response[0]);
    int status = 0;
    if (waitpid(watchdog_pid, &status, 0) < 0 || !WIFEXITED(status) || WEXITSTATUS(status) != 0)
        fail("Watchdog did not exit successfully");
    watchdog_pid = -1;
    if (eg_read_process(worker_pid, &worker_identity, &after) != EG_RESOURCE_OK)
        fail("Resumed identity read failed");
    const double milliseconds = (resume_observed - stop_observed) / 1e6;
    if (milliseconds < 59900 || milliseconds > 62000) fail("Observed timeout outside experiment tolerance");
    printf("{\n  \"schemaVersion\": 1,\n  \"kind\": \"watchdog-timeout-observation\",\n"
           "  \"trials\": 1,\n  \"requestedDurationMilliseconds\": 60000,\n"
           "  \"armSentContinuousNanoseconds\": %llu,\n"
           "  \"stopObservedContinuousNanoseconds\": %llu,\n"
           "  \"lastStoppedContinuousNanoseconds\": %llu,\n"
           "  \"resumeObservedContinuousNanoseconds\": %llu,\n"
           "  \"observedStopToResumeMilliseconds\": %.3f,\n"
           "  \"finalObservationGapMilliseconds\": %.3f,\n"
           "  \"workerPID\": %d,\n  \"watchdogExitCode\": 0,\n"
           "  \"sameIdentityAfterResume\": true,\n  \"passed\": true\n}\n",
           (unsigned long long)armed_at, (unsigned long long)stop_observed,
           (unsigned long long)last_stopped, (unsigned long long)resume_observed,
           milliseconds, (resume_observed - last_stopped) / 1e6, worker_pid);
    return 0;
}
