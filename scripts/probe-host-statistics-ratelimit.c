// 探针：host_statistics(HOST_CPU_LOAD_INFO) 在同一秒内被多次调用时，内核是否返回缓存数据。
//
// 构建与运行：
//   clang -O1 -Wno-deprecated-declarations -o /tmp/ratelimit scripts/probe-host-statistics-ratelimit.c
//   /tmp/ratelimit 12 300    # 先连续调用 12 次，睡 300 ms，再读一次
//   /tmp/ratelimit 1 300     # 对照：只调用 1 次
//
// 若「睡过之后的增量」为 0，说明最后那次拿到的是缓存。结论记在
// crates/rinse-macos/src/cpu.rs 的模块文档里。
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static uint64_t total_ticks(void) {
    host_cpu_load_info_data_t load;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)&load, &count);
    uint64_t total = 0;
    for (int i = 0; i < CPU_STATE_MAX; i++) total += load.cpu_ticks[i];
    return total;
}

static double now_ms(void) {
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1e6;
}

int main(int argc, char **argv) {
    int burst = argc > 1 ? atoi(argv[1]) : 12;
    int gap_ms = argc > 2 ? atoi(argv[2]) : 300;
    double t0 = now_ms();
    uint64_t first = total_ticks();
    uint64_t last = first;
    for (int i = 1; i < burst; i++) last = total_ticks();
    usleep(gap_ms * 1000);
    uint64_t after = total_ticks();
    double t1 = now_ms();
    long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
    printf("burst=%2d gap=%dms elapsed=%.0fms ncpu=%ld delta_after_gap=%llu ticks (expected ~%ld)\n",
           burst, gap_ms, t1 - t0, ncpu, (unsigned long long)(after - last), ncpu * gap_ms / 10);
    return 0;
}
