/* A server serves one stdin/stdout stream in its own WASI process. */
#include <errno.h>
#include <unistd.h>
#include <sys/socket.h>
#include <npth.h>

int npth_init(void) { return 0; }
void npth_protect(void) {}
void npth_unprotect(void) {}
int npth_mutex_lock(npth_mutex_t *m) { return pthread_mutex_trylock(m); }
int npth_mutex_timedlock(npth_mutex_t *m,const struct timespec *t) {
    return pthread_mutex_trylock(m);
}
int npth_clock_gettime(struct timespec *t) { return clock_gettime(CLOCK_REALTIME,t); }
int npth_usleep(unsigned int n) { return usleep(n); }
int npth_create(npth_t *t, const npth_attr_t *a, void *(*f)(void *), void *p) { return ENOTSUP; }
int npth_join(npth_t t, void **p) { return ENOTSUP; }
int npth_setname_np(npth_t t,const char *name) { return ENOTSUP; }
int npth_cond_wait(npth_cond_t *c,npth_mutex_t *m) { return ENOTSUP; }
static int unavailable(void) { errno = ENOTSUP; return -1; }
int initgroups(const char *user, gid_t group) { return unavailable(); }
int socket(int af, int type, int proto) { return unavailable(); }
int socketpair(int af, int type, int proto,int fds[2]) { return unavailable(); }
int connect(int fd,const struct sockaddr *a, socklen_t len) { return unavailable(); }
int bind(int fd,const struct sockaddr *a,socklen_t len) { return unavailable(); }
int getsockname(int fd,struct sockaddr *a,socklen_t *len) { return unavailable(); }
int listen(int fd,int backlog) { return unavailable(); }
int setsockopt(int fd,int level,int opt,const void *val,socklen_t len) { return unavailable(); }
ssize_t sendmsg(int fd,const struct msghdr *msg,int flags) { return unavailable(); }
ssize_t recvmsg(int fd,struct msghdr *msg,int flags) { return unavailable(); }
int npth_select(int n,fd_set *r,fd_set *w,fd_set *e,struct timeval *tv) { return select(n,r,w,e,tv); }

int accept(int fd,struct sockaddr *a,socklen_t *len) { return unavailable(); }
