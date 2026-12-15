// SPDX-License-Identifier: 0BSD
// Run as an unprivileged user in a fresh directory owned by the effective group.
// Pass its absolute guest path to exercise absolute fstatat resolution.
// Define ASHELL_TEST_FORK when the build and host support indexed fork.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

#ifdef ASHELL_TEST_FORK
#include <sys/wait.h>
#endif

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "FAIL line %d: %s (errno=%d)\n", __LINE__, #condition, errno); \
        exit(1); \
    } \
} while (0)

static void check_file(const struct stat *info, mode_t mode) {
    CHECK(S_ISREG(info->st_mode));
    CHECK(info->st_uid == geteuid());
    CHECK(info->st_gid == getegid());
    CHECK((info->st_mode & 07777) == mode);
    CHECK(info->st_size == 1);
}

static void check_same_file(const struct stat *left, const struct stat *right) {
    CHECK(left->st_dev == right->st_dev);
    CHECK(left->st_ino == right->st_ino);
    CHECK(left->st_nlink == right->st_nlink);
    CHECK(left->st_mtim.tv_sec == right->st_mtim.tv_sec);
    CHECK(left->st_mtim.tv_nsec == right->st_mtim.tv_nsec);
}

int main(int argc, char **argv) {
    struct stat home, by_path, info;
    CHECK(geteuid() != 0 && getuid() == geteuid() && getgid() == getegid());

    mode_t original_mask = umask(0077);
    CHECK(original_mask <= 0777);
    CHECK(mkdir("home", 0777) == 0);
    int fd = open("home/key", O_CREAT | O_EXCL | O_RDWR, 0666);
    CHECK(fd >= 0);
    CHECK(write(fd, "x", 1) == 1);

    errno = 0;
    CHECK(stat("home", &home) == 0);
    printf("process uid=%u euid=%u gid=%u egid=%u, home uid=%u gid=%u mode=%04o\n",
           getuid(), geteuid(), getgid(), getegid(),
           home.st_uid, home.st_gid, home.st_mode & 07777);
    // GnuPG checks the home directory against the real user ID.
    CHECK(S_ISDIR(home.st_mode) && home.st_uid == getuid());
    CHECK(home.st_gid == getgid() && (home.st_mode & 07777) == 0700);
    CHECK(stat("home/key", &by_path) == 0);
    check_file(&by_path, 0600);
    CHECK(fstat(fd, &info) == 0);
    check_file(&info, 0600);
    check_same_file(&by_path, &info);
    CHECK(fstatat(AT_FDCWD, "home/key", &info, 0) == 0);
    check_file(&info, 0600);
    check_same_file(&by_path, &info);

    if (argc > 1) {
        char absolute[PATH_MAX];
        int length = snprintf(absolute, sizeof(absolute), "%s/home/key", argv[1]);
        CHECK(argv[1][0] == '/' && length > 0 && (size_t)length < sizeof(absolute));
        CHECK(fstatat(-1, absolute, &info, 0) == 0);
        check_file(&info, 0600);
        check_same_file(&by_path, &info);
    }

#ifdef ASHELL_TEST_FORK
    pid_t child = fork();
    CHECK(child >= 0);
    if (child == 0) {
        CHECK(umask(0) == 0077);
        CHECK(fstat(fd, &info) == 0);
        check_file(&info, 0600);
        check_same_file(&by_path, &info);
        CHECK(stat("home", &info) == 0);
        CHECK(info.st_uid == getuid() && info.st_gid == getgid());
        CHECK((info.st_mode & 07777) == 0700);
        _Exit(0);
    }
    int child_status;
    CHECK(waitpid(child, &child_status, 0) == child);
    CHECK(WIFEXITED(child_status) && WEXITSTATUS(child_status) == 0);
#endif

    int dir = open("home", O_RDONLY | O_DIRECTORY);
    CHECK(dir >= 0);
    CHECK(symlink("key", "home/link") == 0);
    CHECK(lstat("home/link", &info) == 0);
    CHECK(S_ISLNK(info.st_mode));
    CHECK(info.st_uid == geteuid() && info.st_gid == getegid());
    CHECK(info.st_ino != by_path.st_ino);
    CHECK(fstatat(dir, "link", &info, AT_SYMLINK_NOFOLLOW) == 0);
    CHECK(S_ISLNK(info.st_mode));
    CHECK(fstatat(dir, "link", &info, 0) == 0);
    check_file(&info, 0600);
    check_same_file(&by_path, &info);

    CHECK(umask(original_mask) == 0077);
    CHECK(fchmod(fd, 0640) == 0);
    CHECK(stat("home/key", &info) == 0);
    check_file(&info, 0640);
    CHECK(chmod("home/key", 0600) == 0);
    CHECK(fstat(fd, &info) == 0);
    check_file(&info, 0600);
    CHECK(chmod("home", 0000) == 0);
    int denied = stat("home/key", &info);
    int denied_errno = errno;
    // Confined chmod needs read access to verify the target descriptor.
    // Restore the directory through the handle retained before dropping access.
    CHECK(chmod("home", 0700) == -1 && errno == EACCES);
    CHECK(fchmod(dir, 0700) == 0);
    CHECK(stat("home", &home) == 0 && (home.st_mode & 07777) == 0700);
    errno = denied_errno;
    CHECK(denied == -1 && errno == EACCES);
    CHECK(stat("home/missing", &info) == -1 && errno == ENOENT);
    CHECK(fstatat(fd, "key", &info, 0) == -1 && errno == ENOTDIR);
    CHECK(fstatat(dir, "key", &info, -1) == -1 && errno == EINVAL);
    CHECK(fstatat(dir, "", &info, 0) == -1 && errno == ENOENT);

    CHECK(unlink("home/link") == 0);
    CHECK(unlink("home/key") == 0);
    CHECK(fstat(fd, &info) == 0);
    check_file(&info, 0600);
    CHECK(info.st_nlink == 0);
    CHECK(close(fd) == 0);
    CHECK(fstat(fd, &info) == -1 && errno == EBADF);
    CHECK(fchmod(fd, 0600) == -1 && errno == EBADF);
    CHECK(close(dir) == 0);
    CHECK(rmdir("home") == 0);
    puts("PASS POSIX file metadata, chmod, umask and permission failures");
    return 0;
}
