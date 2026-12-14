#include "worker.h"
#include <dlfcn.h>
#include <errno.h>
#include <gpg-error.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <npth.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

extern int ashell_gpg_cli(int, char **);
static atomic_flag used = ATOMIC_FLAG_INIT;
static _Thread_local jmp_buf *command;
static int result;
static _Thread_local int agent_fd = -1;
static int streams[3];
static void (*cleanup[32])(void);
static size_t count;

/* The ios_system fallback invokes a command on an ordinary app thread.
   Neither argv[0] nor an inherited environment authorizes that path. */
static int worker_streams(FILE *files[3]) {
    char path[PATH_MAX];
    uint32_t size = sizeof path;
    if (_NSGetExecutablePath(path, &size))
        return 0;
    const char *name = strrchr(path, '/');
    if (!name)
        return 0;
    name++;
    if (strlen(name) != 12 || strncmp(name, "ShellWorker", 11) ||
        name[11] < 'A' || name[11] > 'Z')
        return 0;
    char suffix[48];
    snprintf(suffix, sizeof suffix, "/%s.appex/%s", name, name);
    if (strlen(path) < strlen(suffix) ||
        strcmp(path + strlen(path) - strlen(suffix), suffix))
        return 0;

    /* exec replaces the environment. Only ios_system can attest that this
       thread runs the registered root of a disposable worker. */
    bool (*registered)(void) = dlsym(RTLD_DEFAULT, "ios_is_registered_worker_root");
    if (!registered || !registered())
        return 0;
    const char *getters[] = {"ios_stdin", "ios_stdout", "ios_stderr"};
    for (int i = 0; i < 3; i++) {
        FILE *(*get_stream)(void) = dlsym(RTLD_DEFAULT, getters[i]);
        files[i] = get_stream ? get_stream() : NULL;
        if (!files[i])
            return 0;
    }
    return 1;
}

/* Only references inside the port's archive are redirected. Never replace
   libc symbols in the extension or close ios_system's borrowed streams. */
ssize_t ashell_gpg_read(int fd, void *buf, size_t n) {
    return read(fd == 0 ? streams[0] : fd, buf, n);
}

ssize_t ashell_gpg_write(int fd, const void *buf, size_t n) {
    return write(fd == 1 || fd == 2 ? streams[fd] : fd, buf, n);
}

int ashell_gpg_atexit(void (*fn)(void)) {
    if (count == sizeof cleanup / sizeof cleanup[0])
        return -1;
    cleanup[count++] = fn;
    return 0;
}

_Noreturn void ashell_gpg_exit(int status) {
    if (!command) {
        /* Never jump across threads. */
        if (agent_fd >= 0)
            shutdown(agent_fd, SHUT_RDWR);
        npth_exit(NULL);
        __builtin_unreachable();
    }
    result = status;
    longjmp(*command, 1);
}

void ashell_gpg_agent_socket(int fd) {
    agent_fd = fd;
}

int ashell_gpg_raise(int sig) {
    ashell_gpg_exit(128 + sig);
}

int ashell_gpg_kill(pid_t pid, int sig) {
    if (sig == 0)
        return kill(pid, 0); /* GnuPG probes stale keyring locks. */
    errno = ENOTSUP;
    return -1;
}

_Noreturn void ashell_gpg_abort(void) {
    ashell_gpg_exit(2);
}

int ashell_gpg_main(int argc, char **argv) {
    FILE *files[3];
    if (!worker_streams(files))
        return 126;
    return ashell_gpg_run(argc, argv, files[0], files[1], files[2]);
}

int ashell_gpg_run(int argc, char **argv, FILE *in, FILE *out, FILE *err) {
    if (argc < 1 || !argv || !argv[0] || !in || !out || !err || atomic_flag_test_and_set(&used))
        return 126;
    streams[0] = fileno(in);
    streams[1] = fileno(out);
    streams[2] = fileno(err);
    for (int i = 0; i < 3; i++) {
        /* Otherwise an agent socket could take a remapped standard number. */
        int flags = fcntl(streams[i], F_GETFL);
        if (fcntl(i, F_GETFD) < 0 || flags < 0 ||
            (flags & O_ACCMODE) == (i == 0 ? O_WRONLY : O_RDONLY))
            return 126;
    }

    sigset_t blocked, previous;
    sigemptyset(&blocked);
    sigaddset(&blocked, SIGPIPE);
    sigset_t pending;
    if (sigpending(&pending))
        return 126;
    if (pthread_sigmask(SIG_BLOCK, &blocked, &previous))
        return 126;
    jmp_buf frame;
    command = &frame;
    if (!setjmp(frame)) {
        for (int i = 0; i < 3; i++)
            _gpgrt_set_std_fd(i, streams[i]);
        result = ashell_gpg_cli(argc, argv);
    }
    while (count)
        cleanup[--count]();
    command = NULL;
    /* Do not deliver a failed worker write to the extension on return. */
    sigset_t after;
    if (!sigismember(&pending, SIGPIPE) && !sigpending(&after) && sigismember(&after, SIGPIPE)) {
        int caught;
        sigwait(&blocked, &caught);
    }
    pthread_sigmask(SIG_SETMASK, &previous, NULL);
    return result;
}
