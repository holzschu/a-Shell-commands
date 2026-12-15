// SPDX-License-Identifier: 0BSD
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define CHECK(condition, label) do { \
    if (!(condition)) { perror(label); exit(1); } \
} while (0)

extern char **environ;

static void read_byte(int fd, char expected) {
    char byte;
    CHECK(read(fd, &byte, 1) == 1 && byte == expected, "read marker");
}

static void open_marker(const char *path, char marker, const char *label) {
    int fd = open(path, O_RDONLY);
    CHECK(fd >= 0, label);
    read_byte(fd, marker);
    CHECK(close(fd) == 0, "close marker");
}

int main(int argc, char **argv) {
    CHECK(argc == 2, "test mode");
    char *args[] = {"/image", NULL};
    struct stat status;
    pid_t child;
    if (strcmp(argv[1], "legacy") == 0) {
        open_marker("/marker", 'm', "legacy open");
        CHECK(chdir("/sub") == 0, "legacy chdir");
        open_marker("marker", 's', "legacy relative open");
        CHECK(posix_spawn(&child, args[0], NULL, NULL, args, environ) == 0, "legacy spawn");
        execve(args[0], args, environ);
        CHECK(0, "legacy exec");
    }
    if (strcmp(argv[1], "error") == 0) {
        // SDK 34 maps lookup failures from its open resolver to ENOENT.
        CHECK(open("/marker", O_RDONLY) == -1 && errno == ENOENT, "root probe open error");
        CHECK(chmod("/marker", 0600) == -1 && errno == EIO, "root probe chmod error");
        CHECK(chdir("/sub") == -1 && errno == EIO, "root probe chdir error");
        CHECK(posix_spawn(&child, args[0], NULL, NULL, args, environ) == EIO, "root probe spawn error");
        CHECK(execve(args[0], args, environ) == -1 && errno == EIO, "root probe exec error");
        return 0;
    }

    open_marker("/marker", 'm', "initial absolute open");
    CHECK(dup2(STDIN_FILENO, 4) == 4, "replace fd 4");
    read_byte(4, 'u');
    open_marker("///marker", 'm', "absolute open after dup2");
    CHECK(fstatat(4, "///", &status, 0) == 0 && S_ISDIR(status.st_mode), "stat root via fd 4");
    CHECK(chdir("/sub") == 0, "absolute chdir");
    open_marker("marker", 's', "relative open after chdir");
    CHECK(chdir("..") == 0, "relative chdir");
    CHECK(chdir("/") == 0, "chdir root");
    CHECK(chdir("/missing") == -1 && errno == ENOENT, "missing chdir");
    CHECK(access("/marker", R_OK) == 0, "readable absolute path");
    CHECK(access("/marker", W_OK) == -1 && errno == EACCES, "refused write access");
    CHECK(chmod("/marker", 0600) == 0, "absolute chmod");
    char long_path[PATH_MAX + 2];
    memset(long_path, 'a', sizeof(long_path) - 1);
    long_path[0] = '/';
    long_path[sizeof(long_path) - 1] = 0;
    CHECK(chmod(long_path, 0600) == -1 && errno == ENAMETOOLONG, "chmod long path");
    CHECK(stat(long_path, &status) == -1 && errno == ENAMETOOLONG, "stat long path");
    CHECK(stat("/missing", &status) == -1 && errno == ENOENT, "missing absolute path");
    CHECK(stat("/io-error", &status) == -1 && errno == EIO, "host path I/O error");
    CHECK(stat("/../outside", &status) == -1 && errno == ENOTCAPABLE, "rejected traversal");
    CHECK(posix_spawn(&child, args[0], NULL, NULL, args, environ) == 0 && child == 23, "absolute spawn");
    CHECK(posix_spawn(&child, "image", NULL, NULL, args, environ) == 0 && child == 23, "relative spawn");
    CHECK(execve("/bad-image", args, environ) == -1 && errno == ENOEXEC, "rejected image");
    CHECK(execve("bad-image", args, environ) == -1 && errno == ENOEXEC, "rejected relative image");
    read_byte(4, 'u');
    execve(args[0], args, environ);
    CHECK(0, "absolute exec");
}
