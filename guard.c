// macOS/Linux only. Open every component beneath the trusted working directory
// by descriptor. A prior lstat or normalized path alone cannot prevent link swaps.
#define _DARWIN_C_SOURCE 1
#define _POSIX_C_SOURCE 200809L
#include <Rinternals.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int beneath(char *path, struct stat *info) {
    int parent = AT_FDCWD;
    for (char *part = path;;) {
        char *next = strchr(part, '/');
        if (next)
            *next = '\0';
        int fd = -1;
        if (*part && strcmp(part, ".") && strcmp(part, "..") &&
            !fstatat(parent, part, info, AT_SYMLINK_NOFOLLOW) &&
            (S_ISDIR(info->st_mode) || (!next && S_ISREG(info->st_mode) &&
                                        info->st_nlink == 1))) {
            int flags = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC;
            fd = openat(parent, part, flags | (next ? O_DIRECTORY : 0));
        }
        if (parent != AT_FDCWD)
            close(parent);
        if (fd < 0)
            return -1;
        if (!next) {
            if (!fstat(fd, info) && (S_ISDIR(info->st_mode) ||
               (S_ISREG(info->st_mode) && info->st_nlink == 1)))
                return fd;
            close(fd);
            return -1;
        }
        parent = fd;
        part = next + 1;
    }
}

// NULL always means incomplete. Never translate errno to a path-bearing message.
SEXP inspect_entry(SEXP relative, SEXP size, SEXP entries) {
    const char *path = CHAR(STRING_ELT(relative, 0));
    char *copy = R_alloc(strlen(path) + 1, 1);
    struct stat info;
    int fd = beneath(strcpy(copy, path), &info);
    if (fd < 0)
        return R_NilValue;
    if (S_ISDIR(info.st_mode)) {
        DIR *dir = fdopendir(fd);
        if (!dir) {
            close(fd);
            return R_NilValue;
        }
        int count = 0, cap = INTEGER(entries)[0];
        SEXP names = PROTECT(allocVector(STRSXP, cap));
        for (;;) {
            errno = 0;
            struct dirent *entry = readdir(dir);
            if (!entry) {
                if (errno)
                    count = -1;
                break;
            }
            if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, ".."))
                continue;
            if (count == cap) {
                count = -1;
                break;
            }
            SET_STRING_ELT(names, count++, mkCharCE(entry->d_name, CE_BYTES));
        }
        closedir(dir);
        SEXP result = count < 0 ? R_NilValue : lengthgets(names, count);
        UNPROTECT(1);
        return result;
    }
    int cap = INTEGER(size)[0];
    if (info.st_size > cap || !(info.st_mode & 0444)) {
        close(fd);
        return R_NilValue;
    }
    SEXP bytes = PROTECT(allocVector(RAWSXP, info.st_size));
    ssize_t used = 0;
    while (used < info.st_size) {
        ssize_t got = read(fd, RAW(bytes) + used, info.st_size - used);
        if (got <= 0)
            break;
        used += got;
    }
    char extra;
    int ok = used == info.st_size && read(fd, &extra, 1) == 0;
    close(fd);
    UNPROTECT(1);
    return ok ? bytes : R_NilValue;
}

#include <sys/resource.h>

// Peak RSS is bytes on Darwin and KiB on Linux.
SEXP peak_mib(void) {
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage))
        return ScalarReal(NA_REAL);
#ifdef __APPLE__
    return ScalarReal(usage.ru_maxrss / 1048576.0);
#else
    return ScalarReal(usage.ru_maxrss / 1024.0);
#endif
}
