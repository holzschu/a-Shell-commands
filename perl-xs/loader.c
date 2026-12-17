#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define HOST(name) __attribute__((import_module("ashell_v1"), import_name(name)))
HOST("library_open") extern uint32_t library_open(const void *, size_t);
HOST("library_symbol") extern uint32_t library_symbol(uint32_t, const char *, size_t);

static char *error;
char *dlerror(void) {
    char *result = error;
    error = NULL;
    return result;
}
int dlclose(void *handle) { return 0; }

void *dlopen(const char *path, int mode) {
    error = "unable to load Wasm library";
    if (!path) return NULL;
    FILE *input = fopen(path, "rb");
    if (!input) return NULL;
    uintptr_t handle = 0;
    if (!fseek(input, 0, SEEK_END)) {
        long count = ftell(input);
        if (count > 0 && count <= 4194304 && !fseek(input, 0, SEEK_SET)) {
            void *bytes = malloc(count);
            if (bytes && fread(bytes, 1, count, input) == (size_t)count)
                handle = library_open(bytes, count);
            free(bytes);
        }
    }
    fclose(input);
    if (handle) error = NULL;
    return (void *)handle;
}

void *dlsym(void *handle, const char *name) {
    uintptr_t slot = library_symbol((uintptr_t)handle, name, strlen(name));
    error = slot ? NULL : "symbol not found in Wasm library";
    return (void *)slot;
}
