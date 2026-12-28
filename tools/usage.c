// Per-process CPU and memory on the phone. iOS's own ps cannot read other processes.
// usage [seconds] : prints name, % of one core, MB, pid
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
int proc_listallpids(void *, int); int proc_name(int, void *, unsigned); int proc_pid_rusage(int, int, void *);
typedef struct { int pid; double cpu, mb; char name[64]; } P;
static mach_timebase_info_data_t tb;
static int snap(P *o) {
    static int pids[4096]; int n = proc_listallpids(pids, sizeof pids), k = 0;
    for (int i = 0; i < n; i++) { struct rusage_info_v4 r; if (proc_pid_rusage(pids[i], RUSAGE_INFO_V4, &r)) continue;
        P *p = &o[k++]; p->pid = pids[i]; p->mb = r.ri_phys_footprint / 1048576.0;
        p->cpu = (double)(r.ri_user_time + r.ri_system_time) * tb.numer / tb.denom / 1e9;
        p->name[0] = 0; proc_name(pids[i], p->name, sizeof p->name); }
    return k;
}
static int by_cpu(const void *a, const void *b) { double x = ((P*)a)->cpu, y = ((P*)b)->cpu; return x < y ? 1 : x > y ? -1 : 0; }
static int by_mb(const void *a, const void *b) { double x = ((P*)a)->mb, y = ((P*)b)->mb; return x < y ? 1 : x > y ? -1 : 0; }
int main(int c, char **v) {
    static P a[4096], b[4096]; int s = c > 1 ? atoi(v[1]) : 10; mach_timebase_info(&tb);
    int n = snap(a); sleep(s); int m = snap(b); double total = 0, mem = 0;
    for (int i = 0; i < m; i++) { double was = 0; for (int j = 0; j < n; j++) if (a[j].pid == b[i].pid) was = a[j].cpu;
        b[i].cpu = (b[i].cpu - was) / s * 100; total += b[i].cpu; mem += b[i].mb; }
    printf("%d processes, %.0f%% of one core in total, %.0f MB\n", m, total, mem);
    qsort(b, m, sizeof(P), by_cpu); puts("-- cpu"); for (int i = 0; i < 14 && i < m; i++) printf("%5.1f%% %5.0fMB %5d %s\n", b[i].cpu, b[i].mb, b[i].pid, b[i].name);
    qsort(b, m, sizeof(P), by_mb); puts("-- memory"); for (int i = 0; i < 22 && i < m; i++) printf("%5.0fMB %5.1f%% %5d %s\n", b[i].mb, b[i].cpu, b[i].pid, b[i].name);
}
