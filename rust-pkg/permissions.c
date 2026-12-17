// SPDX-License-Identifier: 0BSD
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <wasi/libc-find-relpath.h>

__attribute__((import_module("ashell_v1"), import_name("process_chmod_at")))
int32_t ashell_process_chmod_at(uint32_t directory, const char *path, uint32_t length, uint32_t mode);

__attribute__((import_module("ashell_v1"), import_name("process_fchmod")))
int32_t ashell_process_fchmod(int32_t fd, uint32_t mode);

// ashell_v1 wire layout. All fields are little-endian in guest memory.
// Read the entire snapshot from one native stat operation, including the type
// bits in mode, so a path replacement cannot mix metadata from two files.
struct process_stat {
    uint64_t dev, ino, nlink, rdev;
    int64_t size, blksize, blocks;
    int64_t atime_sec, mtime_sec, ctime_sec;
    uint32_t mode, uid, gid;
    uint32_t atime_nsec, mtime_nsec, ctime_nsec;
};

_Static_assert(offsetof(struct process_stat, mode) == 80, "process_stat mode offset");
_Static_assert(sizeof(struct process_stat) == 104, "process_stat size");

__attribute__((import_module("ashell_v1"), import_name("process_stat_at")))
int32_t ashell_process_stat_at(uint32_t dir, const char *path, uint32_t length,
                               uint32_t follow, struct process_stat *out);

__attribute__((import_module("ashell_v1"), import_name("process_fstat")))
int32_t ashell_process_fstat(int32_t fd, struct process_stat *out);

// Only these creation imports carry a mode. The runtime applies its process
// umask in the same capability-checked syscall that creates the object.
__attribute__((import_module("ashell_v1"), import_name("process_open_at")))
int32_t ashell_process_open_at(uint32_t dir, const char *path, uint32_t length,
                               uint32_t flags, uint32_t mode);

__attribute__((import_module("ashell_v1"), import_name("process_mkdir_at")))
int32_t ashell_process_mkdir_at(uint32_t dir, const char *path, uint32_t length,
                                uint32_t mode);

int __real_open(const char *path, int flags, ...);
int __real_openat(int dir, const char *path, int flags, ...);

static int permission_result(int result) {
    if (result >= 0) return 0;
    errno = -result;
    return -1;
}

static int permission_path(const char *path, char **relative, size_t capacity) {
    if (!*path) {
        errno = ENOENT;
        return -1;
    }
    const char *prefix;
    // The process overlay resolves relative paths against the retained cwd.
    int dir = __wasilibc_find_relpath(path, &prefix, relative, capacity);
    // wasi-libc reports a short resolver buffer as ERANGE.
    if (dir < 0 && errno == ERANGE) errno = ENAMETOOLONG;
    return dir;
}

static int permission_path_at(int *dir, const char **path, char *buffer, size_t capacity) {
    if (!**path) {
        errno = ENOENT;
        return -1;
    }
    if (*dir == AT_FDCWD || **path == '/') {
        char *relative = buffer;
        *dir = permission_path(*path, &relative, capacity);
        if (*dir < 0) return -1;
        *path = relative;
    }
    return 0;
}

static int open_creating_at(int dir, const char *path, int flags, mode_t mode) {
    char buffer[PATH_MAX];
    if (permission_path_at(&dir, &path, buffer, sizeof(buffer)) < 0) return -1;
    int fd = ashell_process_open_at(dir, path, strlen(path), flags, mode & 07777);
    if (permission_result(fd) < 0) return -1;
    return fd;
}

int __wrap_open(const char *path, int flags, ...) {
    if (!(flags & O_CREAT)) return __real_open(path, flags);
    va_list arguments;
    va_start(arguments, flags);
    mode_t mode = va_arg(arguments, mode_t);
    va_end(arguments);
    return open_creating_at(AT_FDCWD, path, flags, mode);
}

int __wrap_openat(int dir, const char *path, int flags, ...) {
    if (!(flags & O_CREAT)) return __real_openat(dir, path, flags);
    va_list arguments;
    va_start(arguments, flags);
    mode_t mode = va_arg(arguments, mode_t);
    va_end(arguments);
    return open_creating_at(dir, path, flags, mode);
}

int __wrap_creat(const char *path, mode_t mode) {
    return open_creating_at(AT_FDCWD, path, O_WRONLY | O_CREAT | O_TRUNC, mode);
}

int __wrap_mkdirat(int dir, const char *path, mode_t mode) {
    char buffer[PATH_MAX];
    if (permission_path_at(&dir, &path, buffer, sizeof(buffer)) < 0) return -1;
    return permission_result(ashell_process_mkdir_at(dir, path, strlen(path), mode & 07777));
}

int __wrap_mkdir(const char *path, mode_t mode) {
    return __wrap_mkdirat(AT_FDCWD, path, mode);
}

int __wrap_chmod(const char *path, mode_t mode) {
    char buffer[PATH_MAX];
    char *relative = buffer;
    int dir = permission_path(path, &relative, sizeof(buffer));
    if (dir < 0) return -1;
    return permission_result(ashell_process_chmod_at(dir, relative, strlen(relative), mode));
}

int __wrap_fchmod(int fd, mode_t mode) {
    return permission_result(ashell_process_fchmod(fd, mode));
}

static void copy_stat(struct stat *out, const struct process_stat *info) {
    *out = (struct stat){
        .st_dev = info->dev,
        .st_ino = info->ino,
        .st_nlink = info->nlink,
        .st_mode = info->mode,
        .st_uid = info->uid,
        .st_gid = info->gid,
        .st_rdev = info->rdev,
        .st_size = info->size,
        .st_blksize = info->blksize,
        .st_blocks = info->blocks,
        .st_atim = {info->atime_sec, info->atime_nsec},
        .st_mtim = {info->mtime_sec, info->mtime_nsec},
        .st_ctim = {info->ctime_sec, info->ctime_nsec},
    };
}

int __wrap_fstatat(int dir, const char *path, struct stat *out, int flags) {
    if (flags & ~AT_SYMLINK_NOFOLLOW) {
        errno = EINVAL;
        return -1;
    }
    char buffer[PATH_MAX];
    if (permission_path_at(&dir, &path, buffer, sizeof(buffer)) < 0) return -1;
    struct process_stat info;
    if (permission_result(ashell_process_stat_at(dir, path, strlen(path),
                                                 !(flags & AT_SYMLINK_NOFOLLOW), &info)) < 0)
        return -1;
    copy_stat(out, &info);
    return 0;
}

int __wrap_stat(const char *path, struct stat *out) {
    return __wrap_fstatat(AT_FDCWD, path, out, 0);
}

int __wrap_lstat(const char *path, struct stat *out) {
    return __wrap_fstatat(AT_FDCWD, path, out, AT_SYMLINK_NOFOLLOW);
}

int __wrap_fstat(int fd, struct stat *out) {
    struct process_stat info;
    if (permission_result(ashell_process_fstat(fd, &info)) < 0) return -1;
    copy_stat(out, &info);
    return 0;
}
