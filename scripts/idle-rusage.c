// Disposable hosted measurement only. The caller starts a unique app copy;
// exact executable path and process start identity are checked every sample.
#include <CoreGraphics/CoreGraphics.h>
#include <CoreFoundation/CoreFoundation.h>
#include <libproc.h>
#include <sys/resource.h>
#include <inttypes.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double now(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) exit(2);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static int sample(pid_t pid, const char *expected, struct rusage_info_v4 *out) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid,path,sizeof(path)) <= 0 || strcmp(path,expected)) return 0;
    if (proc_pid_rusage(pid,RUSAGE_INFO_V4,(rusage_info_t *)out)) return 0;
    return 1;
}

// Ignore the status-bar item, but require no substantial on-screen window
// owned by this exact test process. No other window data is read or saved.
static int closed_panel(pid_t pid) {
    CFArrayRef list=CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements,kCGNullWindowID);
    if (!list) return 0;
    int closed=1;
    for (CFIndex i=0;i<CFArrayGetCount(list);i++) {
        CFDictionaryRef row=(CFDictionaryRef)CFArrayGetValueAtIndex(list,i);
        CFNumberRef number=(CFNumberRef)CFDictionaryGetValue(row,kCGWindowOwnerPID);
        int owner=-1;
        if (!number || !CFNumberGetValue(number,kCFNumberIntType,&owner) || owner!=pid) continue;
        CFDictionaryRef bounds=(CFDictionaryRef)CFDictionaryGetValue(row,kCGWindowBounds);
        CGRect rect;
        if (!bounds || !CGRectMakeWithDictionaryRepresentation(bounds,&rect)) {closed=0;break;}
        if (rect.size.width>120 && rect.size.height>100) {closed=0;break;}
    }
    CFRelease(list);
    return closed;
}

int main(int argc,char **argv) {
    if (argc!=3) return 2;
    char *end=NULL;
    long v=strtol(argv[1],&end,10);
    if (!end || *end || v<=0 || v>INT32_MAX) return 2;
    pid_t pid=(pid_t)v;
    struct rusage_info_v4 first={0},last={0};
    if (!sample(pid,argv[2],&first) || !closed_panel(pid)) {
        puts("{\"outcome\":\"inconclusive_initial_identity_or_visible_panel\"}");return 2;
    }
    const double start=now();
    uint64_t peak_footprint=first.ri_phys_footprint,peak_rss=first.ri_resident_size;
    for (int i=0;i<12;i++) {
        struct timespec wait={5,0};
        while(nanosleep(&wait,&wait)!=0) {if(errno!=EINTR) return 2;}
        if (!sample(pid,argv[2],&last) || last.ri_proc_start_abstime!=first.ri_proc_start_abstime || !closed_panel(pid)) {
            puts("{\"outcome\":\"inconclusive_process_changed_or_panel_visible\"}");return 2;
        }
        if(last.ri_phys_footprint>peak_footprint) peak_footprint=last.ri_phys_footprint;
        if(last.ri_resident_size>peak_rss) peak_rss=last.ri_resident_size;
    }
    double elapsed=now()-start;
    if (elapsed<60 || last.ri_user_time<first.ri_user_time || last.ri_system_time<first.ri_system_time ||
        last.ri_pkg_idle_wkups<first.ri_pkg_idle_wkups || last.ri_interrupt_wkups<first.ri_interrupt_wkups) {
        puts("{\"outcome\":\"inconclusive_sample_counters\"}");return 2;
    }
    double cpu=(double)(last.ri_user_time-first.ri_user_time)/1e9+(double)(last.ri_system_time-first.ri_system_time)/1e9;
    printf("{\"outcome\":\"measured_idle\",\"elapsed_s\":%.6f,\"cpu_seconds\":%.9f,\"cpu_percent_one_core\":%.6f,"
           "\"footprint_start_bytes\":%" PRIu64 ",\"footprint_end_bytes\":%" PRIu64 ",\"footprint_sampled_peak_bytes\":%" PRIu64 ","
           "\"rss_sampled_peak_bytes\":%" PRIu64 ",\"package_idle_wakeups\":%" PRIu64 ",\"interrupt_wakeups\":%" PRIu64 ",\"samples\":13}\n",
           elapsed,cpu,cpu/elapsed*100,first.ri_phys_footprint,last.ri_phys_footprint,peak_footprint,peak_rss,
           last.ri_pkg_idle_wkups-first.ri_pkg_idle_wkups,last.ri_interrupt_wkups-first.ri_interrupt_wkups);
    return 0;
}
