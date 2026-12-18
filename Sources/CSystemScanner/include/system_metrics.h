#ifndef CMM_SYSTEM_METRICS_H
#define CMM_SYSTEM_METRICS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint64_t user_ticks;
    uint64_t system_ticks;
    uint64_t idle_ticks;
    uint64_t nice_ticks;
    uint32_t core_count;
} cmm_cpu_ticks_t;

typedef struct {
    uint64_t total_bytes;
    uint64_t active_bytes;
    uint64_t wired_bytes;
    uint64_t compressed_bytes;
    uint64_t inactive_bytes;
    uint64_t free_bytes;
    int32_t pressure_level; // 1 = normal, 2 = warning, 4 = critical
} cmm_memory_stats_t;

typedef struct {
    uint64_t rx_bytes;
    uint64_t tx_bytes;
    char primary_interface[32];
    char ipv4_address[64];
} cmm_network_stats_t;

typedef struct {
    int32_t has_battery;
    int32_t charge_percent;
    int32_t is_charging;
    int32_t is_plugged_in;
    int32_t time_remaining_minutes; // -1 if unknown
    int32_t cycle_count;
    int32_t health_percent;         // -1 if unknown
    double power_watts;             // positive charging, negative discharging
} cmm_battery_stats_t;

typedef struct {
    int32_t pid;
    char name[64];
    uint64_t total_cpu_time_ns;
    uint64_t resident_bytes;
} cmm_process_sample_t;

int cmm_read_cpu_ticks(cmm_cpu_ticks_t *out_ticks);
int cmm_read_memory_stats(cmm_memory_stats_t *out_stats);
int cmm_read_network_stats(cmm_network_stats_t *out_stats);
int cmm_read_battery_stats(cmm_battery_stats_t *out_stats);

/// Populates up to `max_count` processes and returns the number written.
int cmm_read_process_samples(cmm_process_sample_t *out_buffer, int max_count);

#ifdef __cplusplus
}
#endif

#endif
