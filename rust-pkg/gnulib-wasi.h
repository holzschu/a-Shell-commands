#ifndef ASHELL_GNULIB_WASI_H
#define ASHELL_GNULIB_WASI_H

#ifdef ASHELL_GNULIB_OPENDIRAT
// Keep the SDK's two-argument declaration under its original name. Gnulib's
// private four-argument helper is defined and called in a separate namespace.
// Use the SDK's lower-level header so configure can still set dirent.h features.
#include <__header_dirent.h>
#define opendirat ashell_gnulib_opendirat
#else
// Gnulib's time_rz and mktime call this even when the SDK has no TZ database.
void tzset(void);
#endif

#endif
