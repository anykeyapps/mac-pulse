// External observer. Never record a system snapshot, environment or command line.
#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static int read_usage(pid_t pid, struct rusage_info_v4 *usage) {
    return proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)usage);
}

int main(int argc, char **argv) {
    if (argc != 4) return 2;
    int pid = atoi(argv[1]), duration = atoi(argv[2]), warm = atoi(argv[3]);
    if (pid <= 0 || warm < 1 || duration < 1) return 2;
    mach_timebase_info_data_t info;
    if (mach_timebase_info(&info) != KERN_SUCCESS) return 2;
    const double nanos_per_tick = (double)info.numer / info.denom;
    struct rusage_info_v4 start, current;
    for (int i = 1; i <= warm; i++) {
        sleep(1);
        if (read_usage(pid, &start)) return 3;
        if (i <= 5 || i == warm) {
            printf("warm=%d footprint=%.2f startup_peak=%.2f\n", i,
                   start.ri_phys_footprint / 1048576., start.ri_lifetime_max_phys_footprint / 1048576.);
            fflush(stdout);
        }
    }
    uint64_t begin = clock_gettime_nsec_np(CLOCK_MONOTONIC);
    uint64_t peak = start.ri_phys_footprint;
    for (int i = 1; i <= duration; i++) {
        sleep(1);
        if (read_usage(pid, &current) || current.ri_proc_start_abstime != start.ri_proc_start_abstime) return 4;
        if (current.ri_phys_footprint > peak) peak = current.ri_phys_footprint;
        if (i % 30 != 0 && i < duration) continue;
        double elapsed = (clock_gettime_nsec_np(CLOCK_MONOTONIC) - begin) / 1e9;
        double cpu = (current.ri_user_time + current.ri_system_time -
                      start.ri_user_time - start.ri_system_time) * nanos_per_tick / 1e7 / elapsed;
        double child = (current.ri_child_user_time + current.ri_child_system_time -
                        start.ri_child_user_time - start.ri_child_system_time) * nanos_per_tick / 1e7 / elapsed;
        printf("seconds=%.1f cpu=%.4f child=%.4f current=%.2f sampled_peak=%.2f lifetime_peak=%.2f interrupts=%llu idle_wakes=%llu logical_writes=%llu\n",
               elapsed, cpu, child, current.ri_phys_footprint / 1048576., peak / 1048576.,
               current.ri_lifetime_max_phys_footprint / 1048576.,
               current.ri_interrupt_wkups - start.ri_interrupt_wkups,
               current.ri_pkg_idle_wkups - start.ri_pkg_idle_wkups,
               current.ri_logical_writes - start.ri_logical_writes);
        fflush(stdout);
    }
}
