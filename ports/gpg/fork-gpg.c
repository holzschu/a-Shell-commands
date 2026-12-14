#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>

int main(int argc, char **argv) {
    if (!argc) return 64;
    argv[0] = "gpg";
    pid_t pid = fork();
    if (pid < 0) return 100 + errno;
    if (!pid) {
        execvp("gpg", argv);
        _exit(100 + errno);
    }
    int status;
    pid_t waited;
    do {
        waited = waitpid(pid, &status, 0);
    } while (waited < 0 && errno == EINTR);
    if (waited != pid) return 60;
    if (!WIFEXITED(status)) return 61;
    return WEXITSTATUS(status);
}
