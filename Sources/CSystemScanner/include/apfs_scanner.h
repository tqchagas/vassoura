#ifndef CMM_APFS_SCANNER_H
#define CMM_APFS_SCANNER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    CMM_OBJ_OTHER = 0,
    CMM_OBJ_FILE = 1,
    CMM_OBJ_DIR = 2,
    CMM_OBJ_SYMLINK = 3
} cmm_obj_type_t;

typedef struct {
    const char *name;
    uint16_t name_len;
    uint8_t obj_type;
    uint64_t file_id;
    uint64_t alloc_size;
    uint64_t total_size;
    uint32_t link_count;
    int64_t mod_time;
    int64_t acc_time;
} cmm_dir_entry_t;

typedef int (*cmm_entry_callback_t)(const cmm_dir_entry_t *entry, void *context);

/// Returns 0 on success, or errno on open/read failure.
/// Returning non-zero from callback stops iteration early and returns 0.
int cmm_scan_directory(
    const char *dir_path,
    uint64_t expected_dev,
    int check_dev,
    cmm_entry_callback_t callback,
    void *context
);

/// Returns 0 on success and populates *out_dev with the st_dev of path.
int cmm_get_dev(const char *path, uint64_t *out_dev);

#ifdef __cplusplus
}
#endif

#endif
