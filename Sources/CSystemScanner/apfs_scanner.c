#include "apfs_scanner.h"

#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/vnode.h>
#include <unistd.h>

#define CMM_BULK_BUFFER_SIZE (128 * 1024)

int cmm_get_dev(const char *path, uint64_t *out_dev) {
    struct stat st;
    if (lstat(path, &st) != 0) {
        return errno;
    }
    if (out_dev) {
        *out_dev = (uint64_t)st.st_dev;
    }
    return 0;
}

int cmm_scan_directory(
    const char *dir_path,
    uint64_t expected_dev,
    int check_dev,
    cmm_entry_callback_t callback,
    void *context
) {
    if (!dir_path || !callback) {
        return EINVAL;
    }

    int fd = open(dir_path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        return errno;
    }

    if (check_dev) {
        struct stat st;
        if (fstat(fd, &st) != 0) {
            int err = errno;
            close(fd);
            return err;
        }
        if ((uint64_t)st.st_dev != expected_dev) {
            close(fd);
            return 0;
        }
    }

    struct attrlist attr_list;
    memset(&attr_list, 0, sizeof(attr_list));
    attr_list.bitmapcount = ATTR_BIT_MAP_COUNT;
    attr_list.commonattr =
        ATTR_CMN_RETURNED_ATTRS |
        ATTR_CMN_NAME |
        ATTR_CMN_OBJTYPE |
        ATTR_CMN_MODTIME |
        ATTR_CMN_ACCTIME |
        ATTR_CMN_FILEID;
    attr_list.fileattr =
        ATTR_FILE_LINKCOUNT |
        ATTR_FILE_TOTALSIZE |
        ATTR_FILE_ALLOCSIZE;

    char *buffer = (char *)malloc(CMM_BULK_BUFFER_SIZE);
    if (!buffer) {
        close(fd);
        return ENOMEM;
    }

    int result_err = 0;
    int stopped = 0;

    for (;;) {
        int count = getattrlistbulk(fd, &attr_list, buffer, CMM_BULK_BUFFER_SIZE, 0);
        if (count < 0) {
            result_err = errno;
            break;
        }
        if (count == 0) {
            break;
        }

        const char *entry_ptr = buffer;
        for (int i = 0; i < count; i++) {
            uint32_t entry_len = 0;
            memcpy(&entry_len, entry_ptr, sizeof(entry_len));
            if (entry_len == 0) {
                break;
            }

            const char *field_ptr = entry_ptr + sizeof(uint32_t);
            attribute_set_t returned;
            memcpy(&returned, field_ptr, sizeof(returned));
            field_ptr += sizeof(returned);

            if (returned.commonattr & ATTR_CMN_ERROR) {
                // Skip errored entry cleanly
                entry_ptr += entry_len;
                continue;
            }

            cmm_dir_entry_t entry;
            memset(&entry, 0, sizeof(entry));
            entry.link_count = 1;

            // Common attributes in strict bit order:
            if (returned.commonattr & ATTR_CMN_NAME) {
                attrreference_t name_ref;
                memcpy(&name_ref, field_ptr, sizeof(name_ref));
                const char *name_str = field_ptr + name_ref.attr_dataoffset;
                uint32_t raw_len = name_ref.attr_length;
                if (raw_len > 0 && name_str[raw_len - 1] == '\0') {
                    raw_len -= 1;
                }
                entry.name = name_str;
                entry.name_len = raw_len > UINT16_MAX ? UINT16_MAX : (uint16_t)raw_len;
                field_ptr += sizeof(name_ref);
            }

            if (returned.commonattr & ATTR_CMN_OBJTYPE) {
                fsobj_type_t obj_type = 0;
                memcpy(&obj_type, field_ptr, sizeof(obj_type));
                field_ptr += sizeof(obj_type);
                switch (obj_type) {
                    case VREG: entry.obj_type = CMM_OBJ_FILE; break;
                    case VDIR: entry.obj_type = CMM_OBJ_DIR; break;
                    case VLNK: entry.obj_type = CMM_OBJ_SYMLINK; break;
                    default:   entry.obj_type = CMM_OBJ_OTHER; break;
                }
            }

            if (returned.commonattr & ATTR_CMN_MODTIME) {
                struct timespec ts;
                memcpy(&ts, field_ptr, sizeof(ts));
                field_ptr += sizeof(ts);
                entry.mod_time = (int64_t)ts.tv_sec;
            }

            if (returned.commonattr & ATTR_CMN_ACCTIME) {
                struct timespec ts;
                memcpy(&ts, field_ptr, sizeof(ts));
                field_ptr += sizeof(ts);
                entry.acc_time = (int64_t)ts.tv_sec;
            }

            if (returned.commonattr & ATTR_CMN_FILEID) {
                uint64_t fid = 0;
                memcpy(&fid, field_ptr, sizeof(fid));
                field_ptr += sizeof(fid);
                entry.file_id = fid;
            }

            // File attributes in strict bit order (only returned for files):
            if (returned.fileattr & ATTR_FILE_LINKCOUNT) {
                uint32_t lc = 1;
                memcpy(&lc, field_ptr, sizeof(lc));
                field_ptr += sizeof(lc);
                entry.link_count = lc;
            }

            if (returned.fileattr & ATTR_FILE_TOTALSIZE) {
                off_t total = 0;
                memcpy(&total, field_ptr, sizeof(total));
                field_ptr += sizeof(total);
                entry.total_size = total > 0 ? (uint64_t)total : 0;
            }

            if (returned.fileattr & ATTR_FILE_ALLOCSIZE) {
                off_t alloc = 0;
                memcpy(&alloc, field_ptr, sizeof(alloc));
                field_ptr += sizeof(alloc);
                entry.alloc_size = alloc > 0 ? (uint64_t)alloc : 0;
            }

            if (entry.name && entry.name_len > 0) {
                if (callback(&entry, context) != 0) {
                    stopped = 1;
                    break;
                }
            }

            entry_ptr += entry_len;
        }

        if (stopped) {
            break;
        }
    }

    free(buffer);
    close(fd);
    return result_err;
}
