/* patedit's descriptors for the remote connection (src/stream.pat):
 * reading and writing without blocking, waiting on several descriptors,
 * pipes, Unix sockets, files read and written at an offset (the
 * transfers), this program's path, and leaving the session the server
 * was started from. Each function answers with a number: a count,
 * a descriptor, or a negative errno, so the pat side needs no errno of
 * its own. */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

/* wait until some descriptors are ready: fds[i] with events[i] (1 to
 * read, 4 to write); events[i] becomes what happened (POLLIN 1, POLLOUT
 * 4, POLLERR 8, POLLHUP 16, POLLNVAL 32, the same on Linux and macOS).
 * The ready count, 0 at the timeout, -errno on failure (EINTR: 0). */
int64_t pe_poll(int64_t *fds, int64_t *events, int64_t n, int64_t timeout_ms) {
    struct pollfd p[16];
    if (n > 16) n = 16;
    for (int64_t i = 0; i < n; i++) {
        p[i].fd = (int)fds[i];
        p[i].events = (short)events[i];
        p[i].revents = 0;
    }
    int r = poll(p, (nfds_t)n, (int)timeout_ms);
    if (r < 0) {
        for (int64_t i = 0; i < n; i++) events[i] = 0;
        return errno == EINTR ? 0 : -errno;
    }
    for (int64_t i = 0; i < n; i++) events[i] = p[i].revents;
    return r;
}

/* read what is there: the count, 0 at the end, -1 when nothing is there
 * yet (a non-blocking descriptor), -2 on an error */
int64_t pe_read(int64_t fd, uint8_t *buf, int64_t n) {
    ssize_t r = read((int)fd, buf, (size_t)n);
    if (r >= 0) return r;
    if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return -1;
    return -2;
}

/* write from a text at an offset: the count (0 when the descriptor is
 * full), -1 on an error (the other end gone) */
int64_t pe_write(int64_t fd, const char *s, int64_t off, int64_t n) {
    ssize_t r = write((int)fd, s + off, (size_t)n);
    if (r >= 0) return r;
    if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return 0;
    return -1;
}

/* make a descriptor non-blocking and closed on exec */
int64_t pe_nonblock(int64_t fd) {
    fcntl((int)fd, F_SETFD, FD_CLOEXEC);
    return fcntl((int)fd, F_SETFL, fcntl((int)fd, F_GETFL, 0) | O_NONBLOCK) < 0 ? -errno : 0;
}

/* a pipe, both ends closed on exec: out[0] reads, out[1] writes */
int64_t pe_pipe(int64_t *out) {
    int p[2];
    if (pipe(p) < 0) return -errno;
    fcntl(p[0], F_SETFD, FD_CLOEXEC);
    fcntl(p[1], F_SETFD, FD_CLOEXEC);
    out[0] = p[0];
    out[1] = p[1];
    return 0;
}

int64_t pe_close(int64_t fd) { return fd >= 0 ? close((int)fd) : 0; }

static int unix_addr(struct sockaddr_un *a, const char *path) {
    memset(a, 0, sizeof *a);
    a->sun_family = AF_UNIX;
    if (strlen(path) >= sizeof a->sun_path) return -ENAMETOOLONG;
    strcpy(a->sun_path, path);
    return 0;
}

/* a Unix socket listening at a path (non-blocking, closed on exec):
 * the descriptor or -errno (EADDRINUSE when the path exists) */
int64_t pe_listen_unix(const char *path) {
    struct sockaddr_un a;
    int e = unix_addr(&a, path);
    if (e) return e;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -errno;
    if (bind(fd, (struct sockaddr *)&a, sizeof a) < 0 || listen(fd, 16) < 0) {
        e = errno;
        close(fd);
        return -e;
    }
    pe_nonblock(fd);
    return fd;
}

/* a connection to a Unix socket (closed on exec, blocking): the
 * descriptor or -errno (ENOENT, ECONNREFUSED: no server there) */
int64_t pe_connect_unix(const char *path) {
    struct sockaddr_un a;
    int e = unix_addr(&a, path);
    if (e) return e;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -errno;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
#ifdef SO_NOSIGPIPE
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
    if (connect(fd, (struct sockaddr *)&a, sizeof a) < 0) {
        e = errno;
        close(fd);
        return -e;
    }
    return fd;
}

/* the next connection of a listening socket (non-blocking, closed on
 * exec), -1 when none waits */
int64_t pe_accept(int64_t fd) {
    int c = accept((int)fd, NULL, NULL);
    if (c < 0) return -1;
#ifdef SO_NOSIGPIPE
    int one = 1;
    setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
    pe_nonblock(c);
    return c;
}

/* this program's absolute path into buf: its length, 0 when unknown */
int64_t pe_exe_path(uint8_t *buf, int64_t n) {
#ifdef __APPLE__
    char raw[PATH_MAX];
    uint32_t size = sizeof raw;
    if (_NSGetExecutablePath(raw, &size) != 0) return 0;
    char real[PATH_MAX];
    if (!realpath(raw, real)) return 0;
    size_t len = strlen(real);
    if ((int64_t)len >= n) return 0;
    memcpy(buf, real, len);
    return (int64_t)len;
#else
    ssize_t r = readlink("/proc/self/exe", (char *)buf, (size_t)n - 1);
    return r > 0 ? r : 0;
#endif
}

/* a writer whose reader went away gets an error, not SIGPIPE */
int64_t pe_ignore_sigpipe(void) {
    signal(SIGPIPE, SIG_IGN);
    return 0;
}

/* leave the session and process group this process was started in (a
 * server outlives the ssh connection that started it), deaf to SIGHUP */
int64_t pe_detach(void) {
    signal(SIGHUP, SIG_IGN);
    signal(SIGPIPE, SIG_IGN);
    return setsid() < 0 ? -errno : 0;
}

/* send a signal to a process: 0, or -errno (ESRCH: no such process) */
int64_t pe_kill(int64_t pid, int64_t sig) {
    return kill((pid_t)pid, (int)sig) < 0 ? -errno : 0;
}

int64_t pe_getpid(void) { return (int64_t)getpid(); }

/* open a file for the transfers (a fetch, a pasted image): how 0 reads,
 * 1 creates a new file for writing (0600; an existing file or a link
 * there is an error), 2 writes an existing one (not following a link);
 * the descriptor (closed on exec) or -errno */
int64_t pe_open_file(const char *path, int64_t how) {
    int flags = O_RDONLY;
    if (how == 1) flags = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW;
    if (how == 2) flags = O_WRONLY | O_NOFOLLOW;
    int fd = open(path, flags | O_CLOEXEC, 0600);
    return fd < 0 ? -errno : fd;
}

/* read at an offset: the count, 0 at the end, -errno on an error */
int64_t pe_pread(int64_t fd, uint8_t *buf, int64_t n, int64_t off) {
    ssize_t r = pread((int)fd, buf, (size_t)n, (off_t)off);
    return r < 0 ? -errno : r;
}

/* write all of a text's bytes from an offset in it, at an offset in the
 * file: 0, or -errno */
int64_t pe_pwrite(int64_t fd, const char *s, int64_t from, int64_t n, int64_t off) {
    while (n > 0) {
        ssize_t r = pwrite((int)fd, s + from, (size_t)n, (off_t)off);
        if (r < 0) {
            if (errno == EINTR) continue;
            return -errno;
        }
        from += r;
        off += r;
        n -= r;
    }
    return 0;
}

/* whether a path is a regular file (a link followed): its size, -1 when
 * it is not one */
int64_t pe_regular_size(const char *path) {
    struct stat st;
    if (stat(path, &st) < 0 || !S_ISREG(st.st_mode)) return -1;
    return (int64_t)st.st_size;
}
