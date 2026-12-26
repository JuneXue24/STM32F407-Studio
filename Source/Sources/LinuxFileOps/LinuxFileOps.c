#define _GNU_SOURCE
#include "LinuxFileOps.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>

int studio_replace_staged(const char *staging, const char *destination)
{
    struct stat staged, original;
    if (lstat(staging, &staged) || lstat(destination, &original))
        return errno;

    // rename() handles regular files, but cannot replace a nonempty project.
    // An exchange leaves the old tree at the staging path for deferred cleanup.
    if (S_ISDIR(staged.st_mode) && S_ISDIR(original.st_mode))
        return renameat2(AT_FDCWD, staging, AT_FDCWD, destination, RENAME_EXCHANGE) ? errno : 0;
    if (S_ISREG(staged.st_mode) && S_ISREG(original.st_mode))
        return rename(staging, destination) ? errno : 0;
    return EINVAL;
}
