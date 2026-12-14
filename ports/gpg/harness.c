#include "worker.h"
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
    char *probe[] = {"gpg", "--version", NULL};
    if (ashell_gpg_main(2, probe) != 126) {
        fputs("a-Shell entry accepted a non-worker process\n", stderr);
        return 125;
    }
    if (argc == 2 && !strcmp(argv[1], "--closed-standard")) {
        FILE *input = fopen("/dev/null", "r");
        if (!input || close(STDIN_FILENO)) return 1;
        return ashell_gpg_run(2, probe, input, stdout, stderr) == 126 ? 0 : 1;
    }
    if (argc == 2 && !strcmp(argv[1], "--readonly-output")) {
        FILE *output = fopen("/dev/null", "r");
        if (!output) return 1;
        return ashell_gpg_run(2, probe, stdin, output, stderr) == 126 ? 0 : 1;
    }
    int status = ashell_gpg_run(argc, argv, stdin, stdout, stderr);
    if (ashell_gpg_run(2, probe, stdin, stdout, stderr) != 126) {
        fputs("command allowed re-entry\n", stderr);
        return 125;
    }
    if (argc > 1 && !strcmp(argv[argc - 1], "--version"))
        fprintf(stderr, "worker refused, CLI returned %d, re-entry refused\n", status);
    return status;
}
