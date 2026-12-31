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
    CHECK(read(fd, &byte, 1) == 1, "read marker");
    if (byte != expected) {
        fprintf(stderr, "expected marker %c, read %c\n", expected, byte);
        exit(1);
    }
}

static void open_marker(const char *path, char marker, const char *label) {
    int fd = open(path, O_RDONLY);
    CHECK(fd >= 0, label);
    read_byte(fd, marker);
    CHECK(close(fd) == 0, "close marker");
}

static void check_marker_metadata(void) {
    struct stat info;
    CHECK(stat("/marker", &info) == 0, "stat absolute marker");
    CHECK(info.st_mode == (S_IFREG | 0640) && info.st_uid == 1234 &&
          info.st_gid == 2345 && info.st_ino == 42 && info.st_size == 1,
          "stat absolute marker metadata");
}

int main(int argc, char **argv) {
    CHECK(argc == 2, "test mode");
    char *args[] = {"/image", NULL};
    struct stat status;
    pid_t child;
    if (!strcmp(argv[1], "script")) {
        char *script[] = {"/Library/bin/entry", "two words", NULL};
        int error = posix_spawn(&child, script[0], NULL, NULL, script, environ);
        if (error) errno = error;
        CHECK(error == 0 && child == 37, "spawn installed script");
        execve(script[0], script, environ);
        CHECK(0, "exec installed script");
    }
    int check_legacy_cwd = strcmp(argv[1], "legacy-cwd") == 0;
    if (check_legacy_cwd || strcmp(argv[1], "legacy") == 0) {
        char cwd[5];
        if (check_legacy_cwd) {
            CHECK(getcwd(cwd, sizeof(cwd)) == cwd && strcmp(cwd, "/") == 0,
                  "legacy getcwd before chdir");
        }
        open_marker("/marker", 'm', "legacy open");
        check_marker_metadata();
        CHECK(chdir("/sub") == 0, "legacy chdir");
        open_marker("marker", 's', "legacy relative open");
        if (check_legacy_cwd) {
            CHECK(getcwd(cwd, sizeof(cwd)) == NULL && errno == ENOTSUP,
                  "legacy getcwd after chdir");
            CHECK(getcwd(NULL, 0) == NULL && errno == ENOTSUP,
                  "legacy allocated getcwd after chdir");
        }
        CHECK(chdir("..") == -1 && errno == ENOTCAPABLE, "legacy parent walk stays confined");
        CHECK(posix_spawn(&child, args[0], NULL, NULL, args, environ) == 0, "legacy spawn");
        execve(args[0], args, environ);
        CHECK(0, "legacy exec");
    }
    if (strcmp(argv[1], "error") == 0) {
        CHECK(getcwd(NULL, 0) == NULL && errno == EIO, "root probe getcwd error");
        // SDK 34 maps lookup failures from its open resolver to ENOENT.
        CHECK(open("/marker", O_RDONLY) == -1 && errno == ENOENT, "root probe open error");
        CHECK(chmod("/marker", 0600) == -1 && errno == EIO, "root probe chmod error");
        CHECK(stat("/marker", &status) == -1 && errno == EIO, "root probe stat error");
        CHECK(chdir("/sub") == -1 && errno == EIO, "root probe chdir error");
        CHECK(posix_spawn(&child, args[0], NULL, NULL, args, environ) == EIO, "root probe spawn error");
        CHECK(execve(args[0], args, environ) == -1 && errno == EIO, "root probe exec error");
        return 0;
    }

    char cwd[5];
    CHECK(getcwd(cwd, sizeof(cwd)) == cwd && strcmp(cwd, "/") == 0, "initial getcwd");
    open_marker("/marker", 'm', "initial absolute open");
    for (int fd = 3; fd <= 9; fd++) {
        CHECK(dup2(STDIN_FILENO, fd) == fd, "replace low fd");
        read_byte(fd, 'u');
    }
    open_marker("///marker", 'm', "absolute open after dup2");
    check_marker_metadata();
    CHECK(fstatat(4, "///", &status, 0) == 0, "fstatat absolute root after dup2");
    CHECK(status.st_mode == (S_IFDIR | 0750) && status.st_uid == 1234 &&
          status.st_gid == 2345 && status.st_ino == 2, "fstatat retained root metadata");
    CHECK(fstatat(4, "marker", &status, 0) == -1 && errno == ENOTDIR,
          "fstatat relative path still uses fd 4");
    CHECK(chdir("/") == 0, "absolute chdir");
    CHECK(chdir("sub") == 0, "relative chdir into sub");
    open_marker("marker", 's', "relative open after chdir");
    CHECK(chdir("..") == 0, "relative chdir to parent");
    open_marker("marker", 'm', "relative open from parent");
    CHECK(getcwd(cwd, sizeof(cwd)) == cwd && strcmp(cwd, "/") == 0, "getcwd after parent chdir");
    CHECK(chdir("sub") == 0, "return to sub");
    CHECK(getcwd(cwd, sizeof(cwd)) == cwd && strcmp(cwd, "/sub") == 0, "getcwd after child chdir");
    CHECK(getcwd(cwd, sizeof(cwd) - 1) == NULL && errno == ERANGE, "getcwd short buffer");
    CHECK(getcwd(cwd, 0) == NULL && errno == EINVAL, "getcwd zero buffer");
    char *allocated_cwd = getcwd(NULL, 0);
    CHECK(allocated_cwd && strcmp(allocated_cwd, "/sub") == 0, "allocated getcwd");
    free(allocated_cwd);
    CHECK(getcwd(NULL, 4) == NULL && errno == ERANGE, "getcwd short allocation");
    allocated_cwd = getcwd(NULL, sizeof(cwd));
    CHECK(allocated_cwd && strcmp(allocated_cwd, "/sub") == 0, "sized getcwd allocation");
    free(allocated_cwd);
    open_marker("../marker", 'm', "open via parent");
    open_marker("link/../marker", 'n', "open via symlink before parent");
    CHECK(chdir("../..") == -1 && errno == ENOTCAPABLE, "blocked parent escape");
    CHECK(posix_spawn(&child, "../image", NULL, NULL, args, environ) == 0 && child == 23, "spawn via parent");
    CHECK(execve("../bad-image", args, environ) == -1 && errno == ENOEXEC, "exec via parent");
    CHECK(chdir("/before/sub") == 0, "enter directory before ancestor rename");
    open_marker("../marker", 'y', "parent after ancestor rename");
    char deep[162];
    memset(deep, 'd', sizeof(deep) - 1);
    deep[0] = '/';
    deep[sizeof(deep) - 1] = 0;
    CHECK(chdir(deep) == 0, "chdir to long cwd");
    allocated_cwd = getcwd(NULL, 0);
    CHECK(allocated_cwd && strcmp(allocated_cwd, deep) == 0, "getcwd grows allocation");
    free(allocated_cwd);
    CHECK(chdir("/lost") == 0, "enter cwd fixture that is unlinked");
    CHECK(getcwd(NULL, 0) == NULL && errno == ENOENT, "getcwd of unlinked cwd");
    CHECK(chdir("..") == -1 && errno == ENOENT, "parent from unlinked cwd");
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
    CHECK(access(long_path, F_OK) == -1 && errno == ENAMETOOLONG, "access long path");
    CHECK(stat("/missing", &status) == -1 && errno == ENOENT, "missing absolute path");
    CHECK(stat("/io-error", &status) == -1 && errno == EIO, "host path I/O error");
    CHECK(stat("/../outside", &status) == -1 && errno == ENOTCAPABLE, "rejected traversal");
    CHECK(posix_spawn(&child, args[0], NULL, NULL, args, environ) == 0 && child == 23, "absolute spawn");
    CHECK(posix_spawn(&child, "image", NULL, NULL, args, environ) == 0 && child == 23, "relative spawn");
    CHECK(execve("/bad-image", args, environ) == -1 && errno == ENOEXEC, "rejected image");
    CHECK(execve("bad-image", args, environ) == -1 && errno == ENOEXEC, "rejected relative image");
    for (int fd = 3; fd <= 9; fd++) read_byte(fd, 'u');
    execve(args[0], args, environ);
    CHECK(0, "absolute exec");
}
