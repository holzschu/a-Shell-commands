#include <config.h>
#include <ashell/process.h>
#include <errno.h>
#include <langinfo.h>
#include <limits.h>
#include <locale.h>
#include <stdlib.h>
#include "getlocalename_l-unsafe.h"

/* WebView has no process_control import. Keep env's instance-local PID
   and use the overlay's local signal fallback when it queries the host. */
int32_t __wrap_ashell_process_control(int32_t operation, int32_t target, int32_t value) {
    (void)target;
    (void)value;
    switch (operation) {
    case ASHELL_PROCESS_GETPID: return INT32_MAX;
    case ASHELL_PROCESS_GETPPID: return 0;
    default: return -ENOTSUP;
    }
}

/* Preview 1 cannot query RLIMIT_NOFILE. Use Gnulib's own fallback bound. */
int getdtablesize(void) { return INT_MAX; }

/* wasi-libc exposes UTC only. A TZ change cannot reload a time zone. */
void tzset(void) {}

struct string_with_storage getlocalename_l_unsafe(int category, locale_t locale) {
    if (category == LC_ALL) abort();
    if (locale != LC_GLOBAL_LOCALE) {
        const char *name = nl_langinfo_l(NL_LOCALE_NAME(category), locale);
        return (struct string_with_storage){name, STORAGE_OBJECT};
    }
    const char *name = setlocale(category, NULL);
    if (name) return (struct string_with_storage){name, STORAGE_GLOBAL};
    return (struct string_with_storage){"C", STORAGE_INDEFINITE};
}
