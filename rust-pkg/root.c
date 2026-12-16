// SPDX-License-Identifier: BSD-3-Clause
// Extends a-Shell's pinned wasm-process/cwd.c with a retained root selector.
/*
BSD 3-Clause License

Copyright (c) 2019, Nicolas Holzschuch
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its
   contributors may be used to endorse or promote products derived from
   this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
*/
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <wasi/libc-find-relpath.h>

#include <ashell/process.h>

/* A virtual directory selector, never a guest descriptor. */
#define ASHELL_PROCESS_ROOT (INT32_MAX - 1)

__attribute__((import_module("ashell_v1"), import_name("process_has_root")))
int32_t ashell_process_has_root(void);

__attribute__((import_module("ashell_v1"), import_name("process_getcwd")))
int32_t ashell_process_getcwd(char *buffer, uint32_t capacity);

char *__real_getcwd(char *buffer, size_t capacity);
int __real___wasilibc_find_abspath(const char *path, const char **prefix,
                                  const char **relative);
int __real___wasilibc_find_relpath(const char *path, const char **prefix,
                                  char **relative, size_t capacity);
int __real___wasilibc_find_relpath_alloc(const char *path, const char **prefix,
                                        char **relative, size_t *capacity, int can_realloc);

static int read_cwd(char *buffer, size_t capacity) {
    int result = ashell_process_getcwd(buffer, capacity);
    if (result == 0 && (buffer[0] != '/' || !memchr(buffer, '\0', capacity))) return -EIO;
    return result > 0 ? -EIO : result;
}

static char *retained_getcwd(char *buffer, size_t capacity) {
    if (buffer) {
        int result = read_cwd(buffer, capacity);
        if (result == 0) return buffer;
        errno = -result;
        return NULL;
    }

    size_t size = capacity ? capacity : 128;
    for (;;) {
        char *allocated = malloc(size);
        if (!allocated) return NULL;
        int result = read_cwd(allocated, size);
        if (result == 0) return allocated;
        free(allocated);
        if (result != -ERANGE || capacity || size > SIZE_MAX / 2) {
            errno = -result;
            return NULL;
        }
        size *= 2;
    }
}

char *__wrap_getcwd(char *buffer, size_t capacity) {
    int pinned = ashell_process_has_cwd();
    if (pinned < 0) {
        errno = -pinned;
        return NULL;
    }
    if (!pinned) return __real_getcwd(buffer, capacity);
    if (buffer && !capacity) {
        errno = EINVAL;
        return NULL;
    }
    // A legacy preopen permits chdir, but the retained handle has no
    // guest-absolute name without a retained root. Libc's cwd is stale.
    int root = ashell_process_has_root();
    if (root <= 0) {
        errno = root < 0 ? -root : ENOTSUP;
        return NULL;
    }
    return retained_getcwd(buffer, capacity);
}

/* A zero result leaves resolution to wasi-libc's preopen table. */
static int root_path(const char *path, const char **relative) {
    if (*path != '/') return 0;
    int pinned = ashell_process_has_root();
    if (pinned < 0) {
        errno = -pinned;
        return -1;
    }
    if (!pinned) return 0;

    // Leave dot components and symlinks to the host's confined path walk.
    while (*path == '/') path++;
    *relative = *path ? path : ".";
    return ASHELL_PROCESS_ROOT;
}

int __wrap___wasilibc_find_abspath(const char *path, const char **prefix,
                                  const char **relative) {
    int result = root_path(path, relative);
    if (!result) return __real___wasilibc_find_abspath(path, prefix, relative);
    if (result > 0 && prefix) *prefix = "";
    return result;
}

static int pinned_path(const char *path, const char **prefix, char **relative,
                       size_t *capacity, int can_realloc) {
    if (!*path) return 0;
    const char *resolved = path;
    int directory;
    if (*path == '/') {
        directory = root_path(path, &resolved);
        if (directory <= 0) return directory;
    } else {
        int pinned = ashell_process_has_cwd();
        if (pinned < 0) {
            errno = -pinned;
            return -1;
        }
        if (!pinned) return 0;
        // Keep parent walks relative to the live handle. Reconstructing the
        // path from getcwd can switch to a replacement directory after rename.
        directory = ASHELL_PROCESS_CWD;
    }

    size_t length = strlen(resolved) + 1;
    if (length > *capacity) {
        if (!can_realloc) {
            errno = ERANGE;
            return -1;
        }
        char *next = realloc(*relative, length);
        if (!next) {
            return -1;
        }
        *relative = next;
        *capacity = length;
    }
    memmove(*relative, resolved, length);
    if (prefix) *prefix = "";
    return directory;
}

int __wrap___wasilibc_find_relpath(const char *path, const char **prefix,
                                  char **relative, size_t capacity) {
    int result = pinned_path(path, prefix, relative, &capacity, 0);
    return result ? result : __real___wasilibc_find_relpath(path, prefix, relative, capacity);
}

int __wrap___wasilibc_find_relpath_alloc(const char *path, const char **prefix,
                                        char **relative, size_t *capacity, int can_realloc) {
    int result = pinned_path(path, prefix, relative, capacity, can_realloc);
    return result ? result : __real___wasilibc_find_relpath_alloc(path, prefix, relative, capacity, can_realloc);
}

int __wrap_chdir(const char *path) {
    if (!*path) {
        errno = ENOENT;
        return -1;
    }
    const char *prefix;
    char buffer[PATH_MAX];
    char *relative = buffer;
    int dir = __wrap___wasilibc_find_relpath(path, &prefix, &relative, sizeof(buffer));
    if (dir < 0) return -1;
    int result = ashell_process_chdir_at(dir, relative, strlen(relative));
    if (result < 0) {
        errno = -result;
        return -1;
    }
    return 0;
}
