// Test-only worker/controller. Never bundled into the release app.
#include "CResource.h"
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/wait.h>

int main(int argc, char **argv) {
    if (argc == 1) { for (;;) pause(); }
    if (argc != 4 || strcmp(argv[1], "--controller")) return 2;
    int command[2], response[2];
    if (pipe(command) || pipe(response)) return 2;
    pid_t child = fork();
    if (child < 0) return 2;
    if (child == 0) {
        dup2(command[0], STDIN_FILENO); dup2(response[1], STDOUT_FILENO);
        close(command[0]); close(command[1]); close(response[0]); close(response[1]);
        execl(argv[2], argv[2], (char *)NULL);
        _exit(2);
    }
    close(command[0]); close(response[1]);
    EGWatchdogRequest request = {0};
    EGProcessSnapshot target, controller;
    if (eg_read_process((pid_t)atoi(argv[3]), NULL, &target) != EG_RESOURCE_OK ||
        eg_read_process(getpid(), NULL, &controller) != EG_RESOURCE_OK) return 2;
    request.target = target.identity; request.controller = controller.identity;
    request.duration_milliseconds = 60000;
    if (write(command[1], &request, sizeof(request)) != sizeof(request)) return 2;
    char code;
    if (read(response[0], &code, 1) != 1 || code != 'R') return 2;
    if (write(command[1], "A", 1) != 1) return 2;
    if (read(response[0], &code, 1) != 1 || code != 'A') return 2;
    if (read(response[0], &code, 1) != 1 || code != 'S') return 2;
    // Tests kill only this disposable controller after observing STOPPED.
    if (write(STDOUT_FILENO, "S", 1) != 1) return 2;
    for (;;) pause();
}
