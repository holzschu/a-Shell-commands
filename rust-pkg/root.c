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
        if (!capacity) {
            errno = EINVAL;
            return NULL;
        }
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
    return retained_getcwd(buffer, capacity);
}

static int has_parent_component(const char *path, size_t length) {
    for (size_t i = 0; i + 1 < length; i++) {
        if (path[i] == '.' && path[i + 1] == '.' &&
            (i == 0 || path[i - 1] == '/') &&
            (i + 2 == length || path[i + 2] == '/')) return 1;
    }
    return 0;
}

/* The callers already have a retained cwd. Anchor a parent walk at the
 * retained root so that the host can resolve .. and symlinks together. */
static int parent_path(const char *path, size_t length, char **rooted) {
    int root = ashell_process_has_root();
    if (root < 0) {
        errno = -root;
        return -1;
    }
    if (!root) return ASHELL_PROCESS_CWD;

    char *cwd = retained_getcwd(NULL, 0);
    if (!cwd) return -1;
    size_t cwd_length = strlen(cwd);
    if (length > SIZE_MAX - cwd_length - 1) {
        free(cwd);
        errno = ENAMETOOLONG;
        return -1;
    }
    // Drop the initial slash. The only trailing slash can be the root itself.
    char *joined = realloc(cwd, cwd_length + length + 1);
    if (!joined) {
        free(cwd);
        return -1;
    }
    memmove(joined, joined + 1, cwd_length - 1);
    size_t prefix = cwd_length - 1;
    if (prefix) joined[prefix++] = '/';
    memcpy(joined + prefix, path, length);
    joined[prefix + length] = '\0';
    *rooted = joined;
    return ASHELL_PROCESS_ROOT;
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
    char *rooted = NULL;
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
        directory = ASHELL_PROCESS_CWD;
        size_t length = strlen(path);
        if (has_parent_component(path, length)) {
            directory = parent_path(path, length, &rooted);
            if (directory < 0) return -1;
            if (rooted) resolved = rooted;
        }
    }

    size_t length = strlen(resolved) + 1;
    if (length > *capacity) {
        if (!can_realloc) {
            free(rooted);
            errno = ERANGE;
            return -1;
        }
        char *next = realloc(*relative, length);
        if (!next) {
            free(rooted);
            return -1;
        }
        *relative = next;
        *capacity = length;
    }
    memmove(*relative, resolved, length);
    free(rooted);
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

#if defined(ASHELL_WASI_IMAGE_EXEC) || defined(ASHELL_WASI_IMAGE_SPAWN)
static int32_t route_image_path(uint32_t *directory, const char **path, uint32_t *length,
                                char **rooted) {
    if (*directory != ASHELL_PROCESS_CWD || !has_parent_component(*path, *length)) return 0;
    int pinned = ashell_process_has_cwd();
    if (pinned <= 0) return pinned;
    int result = parent_path(*path, *length, rooted);
    if (result < 0) return -errno;
    if (*rooted) {
        *directory = result;
        *path = *rooted;
        *length = strlen(*rooted);
    }
    return 0;
}
#endif

#ifdef ASHELL_WASI_IMAGE_EXEC
int32_t __real_ashell_process_exec_at(uint32_t directory, const char *path, uint32_t length,
    const ashell_process_slice *argv, uint32_t argc,
    const ashell_process_slice *env, uint32_t envc);

int32_t __wrap_ashell_process_exec_at(uint32_t directory, const char *path, uint32_t length,
    const ashell_process_slice *argv, uint32_t argc,
    const ashell_process_slice *env, uint32_t envc) {
    char *rooted = NULL;
    int32_t result = route_image_path(&directory, &path, &length, &rooted);
    if (!result) result = __real_ashell_process_exec_at(directory, path, length, argv, argc, env, envc);
    free(rooted);
    return result;
}
#endif

#ifdef ASHELL_WASI_IMAGE_SPAWN
int32_t __real_ashell_process_spawn_at(uint32_t directory, const char *path, uint32_t length,
    const ashell_process_slice *argv, uint32_t argc, const ashell_process_slice *env, uint32_t envc,
    const ashell_process_action *actions, uint32_t action_count, int32_t *child);

int32_t __wrap_ashell_process_spawn_at(uint32_t directory, const char *path, uint32_t length,
    const ashell_process_slice *argv, uint32_t argc, const ashell_process_slice *env, uint32_t envc,
    const ashell_process_action *actions, uint32_t action_count, int32_t *child) {
    char *rooted = NULL;
    int32_t result = route_image_path(&directory, &path, &length, &rooted);
    if (!result) {
        result = __real_ashell_process_spawn_at(directory, path, length, argv, argc, env, envc,
                                               actions, action_count, child);
    }
    free(rooted);
    return result;
}
#endif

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
