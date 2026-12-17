#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc == 2) return write(STDOUT_FILENO, "X", 1) == 1 ? 7 : 8;
    int ends[2];
    if (pipe(ends)) return 1;
    pid_t pid = fork();
    if (pid < 0) return 2;
    if (!pid) {
        if (close(ends[0])) _exit(3);
        if (ends[1] != STDOUT_FILENO &&
            (dup2(ends[1], STDOUT_FILENO) < 0 || close(ends[1]))) _exit(3);
        char *args[] = {argv[0], "child", NULL};
        execv(argv[0], args);
        perror("execv");
        _exit(4);
    }
    int status;
    if (close(ends[1]) || waitpid(pid, &status, 0) != pid) return 5;
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 7) return 6;
    char byte;
    if (read(ends[0], &byte, 1) != 1 || byte != 'X' || close(ends[0])) return 7;
    puts("fork/exec pipe passed");
    return 0;
}
