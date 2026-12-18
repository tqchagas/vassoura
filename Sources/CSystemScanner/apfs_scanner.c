#include "apfs_scanner.h"

int cmm_scan_directory(
    const char *dir_path,
    uint64_t expected_dev,
    int check_dev,
    cmm_entry_callback_t callback,
    void *context
) {
    (void)dir_path;
    (void)expected_dev;
    (void)check_dev;
    (void)callback;
    (void)context;
    return 0;
}

int cmm_get_dev(const char *path, uint64_t *out_dev) {
    (void)path;
    if (out_dev) {
        *out_dev = 0;
    }
    return 0;
}
