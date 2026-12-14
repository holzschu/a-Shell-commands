/* HTTPS GET transport for the a-Shell worker. No shell parses the URL. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/wait.h>
#include <unistd.h>

enum { max_body = 4194304, max_url = 8192, max_type = 1024 };

char *lynx_fetch(const char *url, size_t *length, char **redirect)
{
    int fds[2], status;
    pid_t pid, result;
    size_t used = 0, capacity = max_body + max_url + max_type + 7;
    ssize_t n;
    char *data, *separator;

    *redirect = NULL;
    if (strncasecmp(url, "https://", 8) || strlen(url) > max_url || strpbrk(url, "\r\n"))
        return NULL;
    data = malloc(capacity + 1);
    if (!data)
        return NULL;
    if (pipe(fds) < 0)
        goto fail;
    pid = fork();
    if (pid == 0) {
        char *args[] = {
            "curl", "-q", "-fsS", "--globoff", "--proto", "=https",
            "--max-time", "25", "--max-filesize", "4194304",
            "-w", "\n%{http_code}:%{redirect_url}\n%{content_type}", "--", (char *)url, NULL
        };
        close(fds[0]);
        if (fds[1] != STDOUT_FILENO) {
            if (dup2(fds[1], STDOUT_FILENO) < 0)
                _exit(126);
            close(fds[1]);
        }
        execvp(args[0], args);
        _exit(127);
    }
    close(fds[1]);
    if (pid < 0) {
        close(fds[0]);
        goto fail;
    }
    do {
        n = read(fds[0], data + used, capacity - used);
        if (n > 0)
            used += (size_t)n;
    } while (used < capacity && (n > 0 || (n < 0 && errno == EINTR)));
    close(fds[0]);
    do {
        result = waitpid(pid, &status, 0);
    } while (result < 0 && errno == EINTR);
    if (result != pid || !WIFEXITED(status) || WEXITSTATUS(status) ||
        n != 0 || used < 6)
        goto fail;

    /* Only the trailer written by curl supplies status and redirect data. */
    data[used] = '\0';
    char *type = data + used;
    while (type > data && type[-1] != '\n')
        --type;
    if (type - data < 6 || (size_t)(data + used - type) > max_type)
        goto fail;
    separator = type - 6;
    while (separator > data && *separator != '\n')
        --separator;
    if (*separator != '\n' || separator[4] != ':' || separator - data > max_body ||
        memchr(separator, '\0', (size_t)(data + used - separator)))
        goto fail;
    type[-1] = '\0';
    *length = (size_t)(separator - data);
    if (!strncmp(separator + 1, "301", 3) || !strncmp(separator + 1, "302", 3) ||
        !strncmp(separator + 1, "303", 3) || !strncmp(separator + 1, "307", 3) ||
        !strncmp(separator + 1, "308", 3)) {
        char *target = separator + 5;
        if (strncasecmp(target, "https://", 8) || strlen(target) > max_url || strpbrk(target, "\r\n"))
            goto fail;
        *redirect = target;
    } else {
        if (separator[1] != '2' || separator[5] || strncasecmp(type, "text/html", 9))
            goto fail;
        /* HTParseFile receives HTML directly, without MIME charset conversion. */
        type += 9;
        type += strspn(type, " \t");
        if (*type) {
            if (*type++ != ';')
                goto fail;
            type += strspn(type, " \t");
            if (strcasecmp(type, "charset=utf-8") && strcasecmp(type, "charset=\"utf-8\"") &&
                strcasecmp(type, "charset=us-ascii") && strcasecmp(type, "charset=\"us-ascii\""))
                goto fail;
        }
    }
    return data;

fail:
    free(data);
    return NULL;
}
