// SPDX-License-Identifier: 0BSD
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <wasi/libc-find-relpath.h>

__attribute__((import_module("ashell_v1"), import_name("process_chmod_at")))
int32_t ashell_process_chmod_at(uint32_t directory, const char *path, uint32_t length, uint32_t mode);

__attribute__((import_module("ashell_v1"), import_name("process_fchmod")))
int32_t ashell_process_fchmod(int32_t fd, uint32_t mode);

static int permission_result(int result) {
    if (result >= 0) return 0;
    errno = -result;
    return -1;
}

int __wrap_chmod(const char *path, mode_t mode) {
    if (!*path) {
        errno = ENOENT;
        return -1;
    }
    const char *prefix;
    char buffer[PATH_MAX];
    char *relative = buffer;
    // The process overlay resolves relative paths against the retained cwd.
    int dir = __wasilibc_find_relpath(path, &prefix, &relative, sizeof(buffer));
    if (dir < 0) {
        // wasi-libc reports a short resolver buffer as ERANGE.
        if (errno == ERANGE) errno = ENAMETOOLONG;
        return -1;
    }
    return permission_result(ashell_process_chmod_at(dir, relative, strlen(relative), mode));
}

int __wrap_fchmod(int fd, mode_t mode) {
    return permission_result(ashell_process_fchmod(fd, mode));
}
