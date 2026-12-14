/* Unsupported POSIX operations in the Preview 1 guest. */
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <pwd.h>
#include <grp.h>
#include <termios.h>
#include <netdb.h>
int h_errno;
struct hostent *gethostbyname(const char *name) { h_errno=1; errno=ENOTSUP; return NULL; }
int socket(int af, int type, int proto) { errno=EAFNOSUPPORT; return -1; }
int connect(int fd, const struct sockaddr *addr, socklen_t len) { errno=ENOTSUP; return -1; }
FILE *tmpfile(void) { errno=EROFS; return NULL; }
