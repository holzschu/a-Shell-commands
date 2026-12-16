// SPDX-License-Identifier: 0BSD
// Run in a fresh writable directory. ASHELL_CREATION_PREVIEW1 builds the same
// creation sequence for a stock WASI runner and leaves the modes for host stat.
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "FAIL line %d: %s (errno=%d)\n", __LINE__, #condition, errno); \
        exit(1); \
    } \
} while (0)

static void close_created(int fd) {
    CHECK(fd >= 0);
    CHECK(close(fd) == 0);
}

#ifndef ASHELL_CREATION_PREVIEW1
static void check_mode(const char *path, mode_t expected) {
    struct stat info;
    CHECK(stat(path, &info) == 0);
    if ((info.st_mode & 07777) != expected) {
        fprintf(stderr, "FAIL %s: mode %04o, expected %04o\n", path, info.st_mode & 07777, expected);
        exit(1);
    }
}
#endif

int main(void) {
#ifndef ASHELL_CREATION_PREVIEW1
    mode_t original_mask = umask(0022);
    CHECK(original_mask <= 0777);
#endif
    CHECK(mkdir("private", 0700) == 0);
    close_created(open("private/regular", O_WRONLY | O_CREAT | O_EXCL, 0600));
    int dir = open("private", O_RDONLY | O_DIRECTORY);
    CHECK(dir >= 0);
    close_created(openat(dir, "read-only", O_RDONLY | O_CREAT | O_EXCL, 0400));
    close_created(creat("private/secret", 0200));
    close_created(creat("private/no-access", 0000));
    CHECK(mkdirat(dir, "searchable", 0500) == 0);
    CHECK(openat(dir, "regular", O_WRONLY | O_CREAT | O_EXCL, 0000) == -1 && errno == EEXIST);
    close_created(openat(dir, "regular", O_WRONLY | O_CREAT | O_TRUNC, 0000));
    close_created(openat(dir, "regular", O_RDONLY));
    CHECK(mkdirat(dir, "searchable", 0000) == -1 && errno == EEXIST);
    CHECK(mkdirat(dir, "", 0700) == -1 && errno == ENOENT);

#ifndef ASHELL_CREATION_PREVIEW1
    check_mode("private", 0700);
    check_mode("private/regular", 0600);
    int sync_fd = open("private/sync", O_WRONLY | O_CREAT | O_SYNC, 0600);
    CHECK(sync_fd >= 0);
    int flags = fcntl(sync_fd, F_GETFL);
    CHECK(flags >= 0 && (flags & O_SYNC) == O_SYNC);
    close_created(sync_fd);
    check_mode("private/sync", 0600);
    check_mode("private/read-only", 0400);
    check_mode("private/secret", 0200);
    check_mode("private/no-access", 0000);
    check_mode("private/searchable", 0500);
    CHECK(umask(0200) == 0022);
    close_created(openat(dir, "masked", O_WRONLY | O_CREAT | O_EXCL, 0600));
    CHECK(mkdirat(dir, "masked-dir", 0700) == 0);
    check_mode("private/masked", 0400);
    check_mode("private/masked-dir", 0500);
    CHECK(umask(original_mask) == 0200);
    puts("PASS POSIX creation modes, umask and existing-file preservation");
#endif
    CHECK(close(dir) == 0);
    return 0;
}
