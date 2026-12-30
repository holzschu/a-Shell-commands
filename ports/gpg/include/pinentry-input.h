#ifndef ASHELL_PINENTRY_INPUT_H
#define ASHELL_PINENTRY_INPUT_H
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <unistd.h>

// Only a readable terminal inherited across exec can carry prompt input.
// Neither the Assuan pipes nor a pathname from the environment qualify.
static int pinentry_input (void)
{
  const char *value = getenv ("ASHELL_PINENTRY_FD");
  char *end;
  if (!value || *value < '1' || *value > '9')
    return -1;
  long fd = strtol (value, &end, 10);
  if (*end || fd < 3 || fd > INT_MAX || !isatty ((int)fd))
    return -1;
  int flags = fcntl ((int)fd, F_GETFL);
  return flags >= 0 && (flags & O_ACCMODE) != O_WRONLY ? (int)fd : -1;
}
#endif
