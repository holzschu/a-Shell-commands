#pragma once
#include_next <sys/socket.h>
#define SO_LINGER 13
#define SO_REUSEADDR 2

int socketpair(int af, int type, int proto, int fds[2]);
