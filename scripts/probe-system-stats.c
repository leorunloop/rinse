/*
 * scripts/probe-system-stats.c — 系统读数口径对账探针（只读）。
 *
 * 用途：为 docs/phase1-system-scan-analysis.md 提供可复现证据——
 *   - CPU 用 host_statistics(HOST_CPU_LOAD_INFO) 的 tick 差分（kern.cp_time 在 macOS 27 已不存在）
 *   - 内存用 host_statistics64(HOST_VM_INFO64) 的页计数，对照活动监视器的 App/联动/被压缩
 *   - 存储用 statfs 的 f_bfree / f_bavail，并打印四种「可用」口径
 *   - 各调用单次成本（微秒）
 *
 * 编译运行：
 *   clang -O2 -o /tmp/probe scripts/probe-system-stats.c && /tmp/probe
 * 注意：输出里的 GB 是十进制（1e9），与界面统一使用的 GiB 不同，勿混用。
 */

#include <mach/mach.h>
#include <mach/host_info.h>
#include <mach/processor_info.h>
#include <mach/mach_host.h>
#include <mach/vm_statistics.h>
#include <sys/mount.h>
#include <sys/sysctl.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double now(void) {
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static int cpu_load(host_cpu_load_info_data_t *out) {
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    return host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)out, &count);
}

static int vm_info(vm_statistics64_data_t *out) {
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    return host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)out, &count);
}

static unsigned long long hw_memsize(void) {
    unsigned long long v = 0; size_t sz = sizeof(v);
    if (sysctlbyname("hw.memsize", &v, &sz, NULL, 0) != 0) return 0;
    return v;
}

static unsigned long long swap_used(void) {
    struct xsw_usage x; size_t sz = sizeof(x);
    if (sysctlbyname("vm.swapusage", &x, &sz, NULL, 0) != 0) return 0;
    return x.xsu_used;
}

int main(void) {
    host_cpu_load_info_data_t a, b;
    if (cpu_load(&a) != KERN_SUCCESS) { printf("cpu fail\n"); return 1; }
    struct timespec t0; clock_gettime(CLOCK_MONOTONIC, &t0);
    vm_statistics64_data_t vm; vm_info(&vm);
    unsigned long long sw0 = swap_used();
    struct statfs fs; statfs("/", &fs);
    struct timespec t1; clock_gettime(CLOCK_MONOTONIC, &t1);

    usleep(1000 * 1000);
    if (cpu_load(&b) != KERN_SUCCESS) { printf("cpu fail2\n"); return 1; }

    double dt = (double)(b.cpu_ticks[CPU_STATE_IDLE] + b.cpu_ticks[CPU_STATE_USER] + b.cpu_ticks[CPU_STATE_SYSTEM] + b.cpu_ticks[CPU_STATE_NICE]
        - (a.cpu_ticks[CPU_STATE_IDLE] + a.cpu_ticks[CPU_STATE_USER] + a.cpu_ticks[CPU_STATE_SYSTEM] + a.cpu_ticks[CPU_STATE_NICE]));
    double du = (double)(b.cpu_ticks[CPU_STATE_USER] - a.cpu_ticks[CPU_STATE_USER]);
    double ds = (double)(b.cpu_ticks[CPU_STATE_SYSTEM] - a.cpu_ticks[CPU_STATE_SYSTEM]);
    double di = (double)(b.cpu_ticks[CPU_STATE_IDLE] - a.cpu_ticks[CPU_STATE_IDLE]);
    double dn = (double)(b.cpu_ticks[CPU_STATE_NICE] - a.cpu_ticks[CPU_STATE_NICE]);
    printf("== CPU (HOST_CPU_LOAD_INFO, ticks delta over %.2fs) ==\n", (double)(t1.tv_sec - t0.tv_sec) + 1.0);
    printf("user=%.1f%% system=%.1f%% idle=%.1f%% nice=%.1f%%  total=%.0f ticks\n",
           du * 100 / dt, ds * 100 / dt, di * 100 / dt, dn * 100 / dt, dt);

    /* per-core */
    natural_t ncpu = 0; processor_info_array_t info = NULL; mach_msg_type_number_t info_cnt = 0;
    if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &ncpu, &info, &info_cnt) == KERN_SUCCESS) {
        printf("== per-core (PROCESSOR_CPU_LOAD_INFO, %u cores) ==\n", ncpu);
        processor_cpu_load_info_t load = (processor_cpu_load_info_t)info;
        for (natural_t i = 0; i < ncpu && i < 4; i++) {
            unsigned int u = load[i].cpu_ticks[CPU_STATE_USER], s = load[i].cpu_ticks[CPU_STATE_SYSTEM], id = load[i].cpu_ticks[CPU_STATE_IDLE];
            printf("  core%u user=%u sys=%u idle=%u (cumulative)\n", i, u, s, id);
        }
        if (ncpu > 4) printf("  ... (%u cores total)\n", ncpu);
        vm_deallocate(mach_task_self(), (vm_address_t)info, info_cnt * sizeof(integer_t));
    }

    printf("== storage (statfs \"/\") ==\n");
    printf("bsize=%u blocks=%llu bfree=%llu bavail=%llu\n", fs.f_bsize,
           (unsigned long long)fs.f_blocks, (unsigned long long)fs.f_bfree, (unsigned long long)fs.f_bavail);
    printf("total=%.2f GB  bfree=%.2f GB  bavail=%.2f GB  used(blocks-bfree)=%.2f GB  used(blocks-bavail)=%.2f GB\n",
           (double)fs.f_blocks * fs.f_bsize / 1e9,
           (double)fs.f_bfree * fs.f_bsize / 1e9,
           (double)fs.f_bavail * fs.f_bsize / 1e9,
           (double)(fs.f_blocks - fs.f_bfree) * fs.f_bsize / 1e9,
           (double)(fs.f_blocks - fs.f_bavail) * fs.f_bsize / 1e9);

    printf("== memory (vm_statistics64, page=%d, total pages=%llu) ==\n", (int)vm_page_size,
           (unsigned long long)((hw_memsize()) / vm_page_size));
    printf("free=%u active=%u inactive=%u speculative=%u wired=%u purgeable=%u\n",
           vm.free_count, vm.active_count, vm.inactive_count, vm.speculative_count, vm.wire_count, vm.purgeable_count);
    printf("anon(internal)=%u filebacked(external)=%u compressor_pages=%u decompress=%llu compress=%llu\n",
           vm.internal_page_count, vm.external_page_count, vm.compressor_page_count,
           vm.decompressions, vm.compressions);
    double ps = (double)vm_page_size;
    printf("wired=%.2f GB  compressed=%.2f GB  anon=%.2f GB  filebacked=%.2f GB\n",
           vm.wire_count * ps / 1e9, vm.compressor_page_count * ps / 1e9,
           vm.internal_page_count * ps / 1e9, vm.external_page_count * ps / 1e9);
    printf("app(appmem=anon-purgeable)=%.2f GB  app(anon)=%.2f GB\n",
           (vm.internal_page_count - vm.purgeable_count) * ps / 1e9, vm.internal_page_count * ps / 1e9);
    printf("used(anon-purgeable+wired+compressed)=%.2f GB / 34.36 GB = %.1f%%\n",
           ((vm.internal_page_count - vm.purgeable_count) + vm.wire_count + vm.compressor_page_count) * ps / 1e9,
           ((vm.internal_page_count - vm.purgeable_count) + vm.wire_count + vm.compressor_page_count) * 100.0 / (34359738368.0 / ps));
    printf("swap used=%llu\n", sw0);

    /* cost measurement */
    int n = 10000; double s = now();
    for (int i = 0; i < n; i++) { host_cpu_load_info_data_t x; cpu_load(&x); }
    double e1 = (now() - s) / n * 1e6;
    s = now();
    for (int i = 0; i < n; i++) { vm_statistics64_data_t x; vm_info(&x); }
    double e2 = (now() - s) / n * 1e6;
    s = now();
    for (int i = 0; i < n; i++) { struct statfs x; statfs("/", &x); }
    double e3 = (now() - s) / n * 1e6;
    s = now();
    for (int i = 0; i < n; i++) { (void)swap_used(); }
    double e4 = (now() - s) / n * 1e6;
    s = now();
    for (int i = 0; i < n; i++) { int v = 0; size_t z = sizeof(v); sysctlbyname("kern.memorystatus_level", &v, &z, NULL, 0); }
    double e5 = (now() - s) / n * 1e6;
    printf("== cost per call (n=%d) ==\n", n);
    printf("host_statistics(HOST_CPU_LOAD_INFO) = %.2f us\n", e1);
    printf("host_statistics64(HOST_VM_INFO64)   = %.2f us\n", e2);
    printf("statfs(\"/\")                         = %.2f us\n", e3);
    printf("sysctlbyname(vm.swapusage)          = %.2f us\n", e4);
    printf("sysctlbyname(memorystatus_level)    = %.2f us\n", e5);
    return 0;
}
