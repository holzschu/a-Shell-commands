#ifndef ASHELL_GPG_WORKER_H
#define ASHELL_GPG_WORKER_H

#include <stdio.h>

/* Private static link boundary for the standalone CLI and worker adapter. */
__attribute__((visibility("hidden")))
int ashell_gpg_run(int argc, char **argv, FILE *in, FILE *out, FILE *err);

/* Link only into a disposable ShellWorker extension. Retire it after
   one call, even on failure. A refused invocation returns 126. */
__attribute__((visibility("default")))
int ashell_gpg_main(int argc, char **argv);

#endif
