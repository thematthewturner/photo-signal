// macOS only. Sample counters without attaching a debugger or reading app data.
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    int pid = atoi(argv[1]), seconds = atoi(argv[2]);
    if (pid <= 0 || seconds < 1 || seconds > 86400) return 2;
    struct rusage_info_v0 first = {0}, sample = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V0, (rusage_info_t *)&first)) {
        perror("proc_pid_rusage");
        return 1;
    }
    mach_timebase_info_data_t scale;
    if (mach_timebase_info(&scale) != KERN_SUCCESS) return 1;
    uint64_t start = mach_absolute_time(), peak = first.ri_resident_size;
    double elapsed = 0;
    while (elapsed < seconds) {
        sleep(seconds - elapsed > 60 ? 60 : (unsigned)(seconds - elapsed + 0.999999));
        if (proc_pid_rusage(pid, RUSAGE_INFO_V0, (rusage_info_t *)&sample) ||
            sample.ri_proc_start_abstime != first.ri_proc_start_abstime) return 1;
        uint64_t ticks = mach_absolute_time() - start;
        elapsed = (double)ticks * scale.numer / scale.denom / 1e9;
        double cpu = (double)(sample.ri_user_time - first.ri_user_time +
                             sample.ri_system_time - first.ri_system_time) / ticks;
        if (sample.ri_resident_size > peak) peak = sample.ri_resident_size;
        printf("seconds=%.2f cpu_pct=%.5f package_wakes=%llu interrupt_wakes=%llu rss_MiB=%.2f sampled_peak_MiB=%.2f\n",
               elapsed, cpu * 100, sample.ri_pkg_idle_wkups - first.ri_pkg_idle_wkups,
               sample.ri_interrupt_wkups - first.ri_interrupt_wkups,
               sample.ri_resident_size / 1048576., peak / 1048576.);
        fflush(stdout);
    }
}
