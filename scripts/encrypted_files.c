/*
 * Print the paths of files that are still encrypted.
 *
 * Usage: encrypted_files < LIST
 *
 * LIST holds NUL-separated paths (e.g. from `find -print0`). Each regular file
 * whose raw bytes start with the encryption header is printed NUL-terminated.
 *
 * Programs granted transparent decryption (cat, perl, python, nvim, ...) read
 * the decrypted bytes and never see the header. This program is built locally
 * by brew-no-sandbox, so it has no such permission and reads the raw bytes.
 *
 * Exit status: 0 on success, 1 if any path could not be inspected, 2 on usage
 * or output errors. Inspection errors are reported on stderr. Unreadable files
 * (EACCES/EPERM) are only warned about: nothing could decrypt them anyway.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char header[] = "%TSD-Header-###%";

/* Return 1 if encrypted, 0 if not (or not a regular file), -1 on error. */
static int encrypted(const char *path)
{
    char buffer[sizeof(header) - 1];
    size_t total = 0;
    struct stat st;
    /* Never follow a link: the caller selects regular files only. */
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        /* A file removed or replaced by a link since the scan is not ours. */
        return (errno == ENOENT || errno == ELOOP) ? 0 : -1;
    }
    if (fstat(fd, &st) != 0) {
        int read_errno = errno;
        close(fd);
        errno = read_errno;
        return -1;
    }
    if (!S_ISREG(st.st_mode)) {
        close(fd);
        return 0;
    }
    while (total < sizeof(buffer)) {
        ssize_t n = read(fd, buffer + total, sizeof(buffer) - total);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            int read_errno = errno;
            close(fd);
            errno = read_errno;
            return -1;
        }
        if (n == 0) {
            break;
        }
        total += (size_t)n;
    }
    close(fd);
    return total == sizeof(buffer) && memcmp(buffer, header, sizeof(buffer)) == 0;
}

int main(int argc, char **argv)
{
    char *path = NULL;
    size_t capacity = 0;
    ssize_t length;
    int status = 0;
    (void)argv;
    if (argc != 1) {
        fputs("usage: encrypted_files < NUL-separated-path-list\n", stderr);
        return 2;
    }
    while ((length = getdelim(&path, &capacity, '\0', stdin)) > 0) {
        int result;
        if (path[length - 1] == '\0') {
            length--;
        }
        if (length == 0) {
            continue;
        }
        path[length] = '\0';
        result = encrypted(path);
        if (result < 0 && (errno == EACCES || errno == EPERM)) {
            fprintf(stderr, "encrypted_files: warning: skipped %s: %s\n", path, strerror(errno));
        } else if (result < 0) {
            fprintf(stderr, "encrypted_files: %s: %s\n", path, strerror(errno));
            status = 1;
        } else if (result > 0) {
            if (fwrite(path, 1, (size_t)length + 1, stdout) != (size_t)length + 1) {
                free(path);
                return 2;
            }
        }
    }
    free(path);
    if (ferror(stdin)) {
        perror("encrypted_files: stdin");
        return 2;
    }
    if (fflush(stdout) != 0) {
        perror("encrypted_files: stdout");
        return 2;
    }
    return status;
}
