/*
 * runtime: run a program once and print the time it took.
 *
 *   runtime [-c CPU] [-o FILE] program [args...]
 *
 * Starts the program with fork and execv, its stdout sent to FILE (default
 * /dev/null), waits for it with wait4 and prints one line:
 *
 *   real_s user_s sys_s status
 *
 * real_s is the wall time between fork and the end of wait4, measured with
 * clock_gettime(CLOCK_MONOTONIC); user_s and sys_s are the CPU times of the
 * child from wait4's rusage; status is the exit code (128 + N if killed by
 * signal N). -c pins the child to one CPU with sched_setaffinity (Linux only).
 * Used by bench/bounds/run.sh.
 */
#ifdef __linux__
#define _GNU_SOURCE
#include <sched.h>
#endif
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static void usage(void) {
    fprintf(stderr, "usage: runtime [-c CPU] [-o FILE] program [args...]\n");
    exit(2);
}

static double seconds(struct timespec t) {
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static double tv_seconds(struct timeval t) {
    return (double)t.tv_sec + (double)t.tv_usec / 1e6;
}

static void pin(int cpu) {
#ifdef __linux__
    cpu_set_t set;
    CPU_ZERO(&set);
    CPU_SET(cpu, &set);
    if (sched_setaffinity(0, sizeof set, &set) != 0) {
        fprintf(stderr, "runtime: sched_setaffinity(%d): %s\n", cpu, strerror(errno));
        _exit(126);
    }
#else
    (void)cpu;
    fprintf(stderr, "runtime: -c needs Linux (sched_setaffinity)\n");
    _exit(126);
#endif
}

static void child(char** argv, const char* out, int cpu) {
    int fd = open(out, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0 || dup2(fd, 1) < 0) {
        fprintf(stderr, "runtime: %s: %s\n", out, strerror(errno));
        _exit(126);
    }
    close(fd);
    if (cpu >= 0) pin(cpu);
    execv(argv[0], argv);
    fprintf(stderr, "runtime: %s: %s\n", argv[0], strerror(errno));
    _exit(127);
}

int main(int argc, char** argv) {
    const char* out = "/dev/null";
    int cpu = -1;
    int i = 1;
    while (i < argc && argv[i][0] == '-') {
        if (!strcmp(argv[i], "-c") && i + 1 < argc) cpu = atoi(argv[i + 1]);
        else if (!strcmp(argv[i], "-o") && i + 1 < argc) out = argv[i + 1];
        else usage();
        i += 2;
    }
    if (i >= argc) usage();

    struct timespec t0, t1;
    struct rusage ru;
    int status = 0;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    pid_t pid = fork();
    if (pid < 0) {
        fprintf(stderr, "runtime: fork: %s\n", strerror(errno));
        return 126;
    }
    if (pid == 0) child(argv + i, out, cpu);
    if (wait4(pid, &status, 0, &ru) < 0) {
        fprintf(stderr, "runtime: wait4: %s\n", strerror(errno));
        return 126;
    }
    clock_gettime(CLOCK_MONOTONIC, &t1);

    int code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
    printf("%.6f %.6f %.6f %d\n", seconds(t1) - seconds(t0), tv_seconds(ru.ru_utime),
           tv_seconds(ru.ru_stime), code);
    return 0;
}
