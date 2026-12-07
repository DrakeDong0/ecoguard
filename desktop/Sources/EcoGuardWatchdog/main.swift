import CResource
import Darwin

// Private pipe-only helper; it accepts no commands or executable paths to launch.
exit(Int32(eg_watchdog_main(STDIN_FILENO, STDOUT_FILENO)))
