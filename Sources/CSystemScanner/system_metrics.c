#include "system_metrics.h"

#include <arpa/inet.h>
#include <CoreFoundation/CoreFoundation.h>
#include <ifaddrs.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <mach/processor_info.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <netinet/in.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

int cmm_read_cpu_ticks(cmm_cpu_ticks_t *out_ticks) {
    if (!out_ticks) return -1;
    memset(out_ticks, 0, sizeof(*out_ticks));

    natural_t num_cpus = 0;
    processor_info_array_t cpu_info = NULL;
    mach_msg_type_number_t num_cpu_info = 0;

    kern_return_t kr = host_processor_info(
        mach_host_self(),
        PROCESSOR_CPU_LOAD_INFO,
        &num_cpus,
        &cpu_info,
        &num_cpu_info
    );
    if (kr != KERN_SUCCESS || !cpu_info) {
        return -1;
    }

    out_ticks->core_count = (uint32_t)num_cpus;
    for (natural_t i = 0; i < num_cpus; i++) {
        size_t base = (size_t)CPU_STATE_MAX * i;
        out_ticks->user_ticks += (uint64_t)(uint32_t)cpu_info[base + CPU_STATE_USER];
        out_ticks->system_ticks += (uint64_t)(uint32_t)cpu_info[base + CPU_STATE_SYSTEM];
        out_ticks->idle_ticks += (uint64_t)(uint32_t)cpu_info[base + CPU_STATE_IDLE];
        out_ticks->nice_ticks += (uint64_t)(uint32_t)cpu_info[base + CPU_STATE_NICE];
    }

    vm_deallocate(mach_task_self(), (vm_address_t)cpu_info, num_cpu_info * sizeof(integer_t));
    return 0;
}

int cmm_read_memory_stats(cmm_memory_stats_t *out_stats) {
    if (!out_stats) return -1;
    memset(out_stats, 0, sizeof(*out_stats));

    uint64_t memsize = 0;
    size_t len = sizeof(memsize);
    if (sysctlbyname("hw.memsize", &memsize, &len, NULL, 0) == 0) {
        out_stats->total_bytes = memsize;
    }

    vm_size_t page_size = 0;
    host_page_size(mach_host_self(), &page_size);

    vm_statistics64_data_t vm_stat;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm_stat, &count) != KERN_SUCCESS) {
        return -1;
    }

    out_stats->active_bytes = (uint64_t)vm_stat.active_count * (uint64_t)page_size;
    out_stats->wired_bytes = (uint64_t)vm_stat.wire_count * (uint64_t)page_size;
    out_stats->compressed_bytes = (uint64_t)vm_stat.compressor_page_count * (uint64_t)page_size;
    out_stats->inactive_bytes = (uint64_t)vm_stat.inactive_count * (uint64_t)page_size;
    out_stats->free_bytes = ((uint64_t)vm_stat.free_count + (uint64_t)vm_stat.speculative_count) * (uint64_t)page_size;

    int32_t pressure = 1;
    size_t p_len = sizeof(pressure);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &p_len, NULL, 0) == 0) {
        out_stats->pressure_level = pressure;
    } else {
        out_stats->pressure_level = 1;
    }

    return 0;
}

int cmm_read_network_stats(cmm_network_stats_t *out_stats) {
    if (!out_stats) return -1;
    memset(out_stats, 0, sizeof(*out_stats));

    struct ifaddrs *ifap = NULL;
    if (getifaddrs(&ifap) != 0 || !ifap) {
        return -1;
    }

    uint64_t best_en_traffic = 0;

    for (struct ifaddrs *ifa = ifap; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_name || !ifa->ifa_addr) continue;
        unsigned int flags = ifa->ifa_flags;
        if (!(flags & IFF_UP) || (flags & IFF_LOOPBACK)) continue;

        const char *name = ifa->ifa_name;
        int is_en = (strncmp(name, "en", 2) == 0);

        if (ifa->ifa_addr->sa_family == AF_LINK && ifa->ifa_data) {
            // Count physical Ethernet/Wi-Fi interfaces (`en*`) to avoid double-counting VPN/utun/awdl
            if (is_en) {
                const struct if_data *data = (const struct if_data *)ifa->ifa_data;
                out_stats->rx_bytes += (uint64_t)data->ifi_ibytes;
                out_stats->tx_bytes += (uint64_t)data->ifi_obytes;
                uint64_t total = (uint64_t)data->ifi_ibytes + (uint64_t)data->ifi_obytes;
                if (total > best_en_traffic || out_stats->primary_interface[0] == '\0') {
                    best_en_traffic = total;
                    strlcpy(out_stats->primary_interface, name, sizeof(out_stats->primary_interface));
                }
            }
        } else if (ifa->ifa_addr->sa_family == AF_INET && is_en) {
            const struct sockaddr_in *sin = (const struct sockaddr_in *)ifa->ifa_addr;
            char ip_buf[INET_ADDRSTRLEN];
            if (inet_ntop(AF_INET, &sin->sin_addr, ip_buf, sizeof(ip_buf))) {
                if (out_stats->ipv4_address[0] == '\0' || strcmp(name, out_stats->primary_interface) == 0) {
                    strlcpy(out_stats->ipv4_address, ip_buf, sizeof(out_stats->ipv4_address));
                    if (out_stats->primary_interface[0] == '\0') {
                        strlcpy(out_stats->primary_interface, name, sizeof(out_stats->primary_interface));
                    }
                }
            }
        }
    }

    freeifaddrs(ifap);
    return 0;
}

static int cmm_cf_dict_get_int(CFDictionaryRef dict, CFStringRef key, int32_t *out_val) {
    CFTypeRef ref = CFDictionaryGetValue(dict, key);
    if (!ref || CFGetTypeID(ref) != CFNumberGetTypeID()) return 0;
    return CFNumberGetValue((CFNumberRef)ref, kCFNumberSInt32Type, out_val) ? 1 : 0;
}

int cmm_read_battery_stats(cmm_battery_stats_t *out_stats) {
    if (!out_stats) return -1;
    memset(out_stats, 0, sizeof(*out_stats));
    out_stats->time_remaining_minutes = -1;
    out_stats->health_percent = -1;

    CFTypeRef ps_info = IOPSCopyPowerSourcesInfo();
    if (!ps_info) return 0;

    CFArrayRef ps_list = IOPSCopyPowerSourcesList(ps_info);
    if (ps_list && CFArrayGetCount(ps_list) > 0) {
        CFIndex count = CFArrayGetCount(ps_list);
        for (CFIndex i = 0; i < count; i++) {
            CFTypeRef ps = CFArrayGetValueAtIndex(ps_list, i);
            CFDictionaryRef desc = IOPSGetPowerSourceDescription(ps_info, ps);
            if (!desc) continue;

            CFStringRef type = (CFStringRef)CFDictionaryGetValue(desc, CFSTR(kIOPSTypeKey));
            if (type && CFEqual(type, CFSTR(kIOPSInternalBatteryType))) {
                out_stats->has_battery = 1;
                int32_t cur = 0, max_cap = 100;
                cmm_cf_dict_get_int(desc, CFSTR(kIOPSCurrentCapacityKey), &cur);
                cmm_cf_dict_get_int(desc, CFSTR(kIOPSMaxCapacityKey), &max_cap);
                out_stats->charge_percent = max_cap > 0 ? (int32_t)((cur * 100) / max_cap) : cur;

                CFBooleanRef charging = (CFBooleanRef)CFDictionaryGetValue(desc, CFSTR(kIOPSIsChargingKey));
                out_stats->is_charging = (charging && CFBooleanGetValue(charging)) ? 1 : 0;

                CFStringRef state = (CFStringRef)CFDictionaryGetValue(desc, CFSTR(kIOPSPowerSourceStateKey));
                out_stats->is_plugged_in = (state && CFEqual(state, CFSTR(kIOPSACPowerValue))) ? 1 : 0;

                int32_t time_rem = -1;
                if (out_stats->is_charging) {
                    if (cmm_cf_dict_get_int(desc, CFSTR(kIOPSTimeToFullChargeKey), &time_rem) && time_rem >= 0) {
                        out_stats->time_remaining_minutes = time_rem;
                    }
                } else {
                    if (cmm_cf_dict_get_int(desc, CFSTR(kIOPSTimeToEmptyKey), &time_rem) && time_rem >= 0) {
                        out_stats->time_remaining_minutes = time_rem;
                    }
                }
                break;
            }
        }
    }

    if (ps_list) CFRelease(ps_list);
    CFRelease(ps_info);

    if (!out_stats->has_battery) {
        return 0;
    }

    // Read cycle count, design capacity (health), and instantaneous power from AppleSmartBattery
    io_service_t battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"));
    if (battery != IO_OBJECT_NULL) {
        CFMutableDictionaryRef props = NULL;
        if (IORegistryEntryCreateCFProperties(battery, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS && props) {
            int32_t cycles = 0;
            if (cmm_cf_dict_get_int(props, CFSTR("CycleCount"), &cycles)) {
                out_stats->cycle_count = cycles;
            }

            int32_t design_cap = 0, raw_max_cap = 0, nom_cap = 0;
            cmm_cf_dict_get_int(props, CFSTR("DesignCapacity"), &design_cap);
            cmm_cf_dict_get_int(props, CFSTR("AppleRawMaxCapacity"), &raw_max_cap);
            cmm_cf_dict_get_int(props, CFSTR("NominalChargeCapacity"), &nom_cap);
            int32_t effective_max = raw_max_cap > 0 ? raw_max_cap : nom_cap;
            if (design_cap > 0 && effective_max > 0) {
                int32_t health = (int32_t)((effective_max * 100) / design_cap);
                out_stats->health_percent = health > 100 ? 100 : health;
            }

            int32_t voltage_mv = 0, amperage_ma = 0;
            if (cmm_cf_dict_get_int(props, CFSTR("Voltage"), &voltage_mv) &&
                cmm_cf_dict_get_int(props, CFSTR("InstantAmperage"), &amperage_ma)) {
                out_stats->power_watts = ((double)voltage_mv * (double)amperage_ma) / 1000000.0;
            }

            CFRelease(props);
        }
        IOObjectRelease(battery);
    }

    return 0;
}

int cmm_read_process_samples(cmm_process_sample_t *out_buffer, int max_count) {
    if (!out_buffer || max_count <= 0) return 0;

    int byte_count = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (byte_count <= 0) return 0;

    int pid_capacity = byte_count / (int)sizeof(pid_t) + 32;
    pid_t *pids = (pid_t *)malloc((size_t)pid_capacity * sizeof(pid_t));
    if (!pids) return 0;

    int actual_bytes = proc_listpids(PROC_ALL_PIDS, 0, pids, pid_capacity * (int)sizeof(pid_t));
    int num_pids = actual_bytes > 0 ? (actual_bytes / (int)sizeof(pid_t)) : 0;

    int written = 0;
    for (int i = 0; i < num_pids && written < max_count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;

        struct proc_taskinfo task_info;
        int res = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task_info, (int)sizeof(task_info));
        if (res != (int)sizeof(task_info)) continue;

        char name_buf[64];
        memset(name_buf, 0, sizeof(name_buf));
        if (proc_name(pid, name_buf, (uint32_t)sizeof(name_buf)) <= 0) {
            continue;
        }

        out_buffer[written].pid = (int32_t)pid;
        strlcpy(out_buffer[written].name, name_buf, sizeof(out_buffer[written].name));
        out_buffer[written].total_cpu_time_ns = task_info.pti_total_user + task_info.pti_total_system;
        out_buffer[written].resident_bytes = task_info.pti_resident_size;
        written++;
    }

    free(pids);
    return written;
}
