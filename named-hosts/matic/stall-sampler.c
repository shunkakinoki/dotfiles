// Captures block-layer state in RAM while the disk is not answering.
//
// Everything that could need the disk happens before the loop: memory is
// locked, files are found and opened, and buffers are static. The loop only
// reads sysfs, procfs, and debugfs and writes to the runtime directory, which
// must be a tmpfs. It never logs, because the journal is on the frozen disk.
//
// It also asks the kernel to look at the disk's queue again, as the kernel does
// by itself for every flush. That releases a request nothing is working on.
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#ifndef PR_SET_IO_FLUSHER
#define PR_SET_IO_FLUSHER 57
#endif

enum {
  MAX_DEVICES = 8,
  MAX_TASKS = 4,
  MAX_LISTS = 1024,
  MAX_SEEN = 4096,
  MAX_PENDING = 4,
  FAST_SAMPLES = 60,
  SLOW_EVERY = 10,
  KICK_AFTER = 2,
  FLUSH_PATIENCE = 3,
  LIST_BYTES = 16 << 10,
  SAMPLE_BYTES = 256 << 10,
  THREAD_BYTES = 32 << 10,
  DETAIL_BYTES = 8 << 20,
  FILE_BYTES = 9 << 20,
};

struct source {
  char path[256];
  int fd;
};

struct tracker {
  char name[64];
  struct source stat, inflight, stack;
  char stat_text[512], inflight_text[64];
  unsigned long long progress;
  bool outstanding, stacked, waiting_now;
  unsigned long long progress_now;
  double since;
};

struct list {
  struct source source;
  const char *label;
  bool takes_lock;
};

struct seen {
  unsigned long long request;
  double first;
  unsigned sample;
};

static const char *sys_root, *proc_root, *run_dir, *disk;
static double stall_seconds;
static long tick_ms;

static struct tracker devices[MAX_DEVICES], tasks[MAX_TASKS], flushes;
static struct source queue_control;
static int device_count, task_count, list_count;
static struct list lists[MAX_LISTS];
static struct source pressure, memory_pressure, cpu_pressure, meminfo;
static DIR *processes;
static struct seen seen[MAX_SEEN];

static char text[64 << 10];
static char out[SAMPLE_BYTES + (128 << 10)];
static size_t out_used;
static char partial_path[512], final_path[512];
static int capture = -1;
static size_t capture_bytes;
static unsigned sample_number, dropped;
static bool memory_locked, io_flusher;
static volatile sig_atomic_t stopping;

static void on_stop(int signal_number) {
  (void)signal_number;
  stopping = 1;
}
static void on_alarm(int signal_number) { (void)signal_number; }

static double now_monotonic(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec + ts.tv_nsec / 1e9;
}

static void utc(char *buffer, size_t size, const char *format) {
  time_t now = time(NULL);
  struct tm tm;
  gmtime_r(&now, &tm);
  strftime(buffer, size, format, &tm);
}

__attribute__((format(printf, 1, 2))) static void put(const char *format, ...) {
  va_list args;
  va_start(args, format);
  size_t room = sizeof(out) - out_used;
  int wrote = vsnprintf(out + out_used, room, format, args);
  va_end(args);
  if (wrote > 0)
    out_used += (size_t)wrote < room ? (size_t)wrote : room - 1;
}

static void flush_out(void) {
  size_t done = 0;
  while (capture >= 0 && done < out_used) {
    ssize_t wrote = write(capture, out + done, out_used - done);
    if (wrote < 0 && errno == EINTR)
      continue;
    if (wrote <= 0)
      break;
    done += (size_t)wrote;
  }
  capture_bytes += done;
  out_used = 0;
}

__attribute__((format(printf, 2, 3))) static void
source_open(struct source *source, const char *format, ...) {
  va_list args;
  va_start(args, format);
  vsnprintf(source->path, sizeof(source->path), format, args);
  va_end(args);
  source->fd = open(source->path, O_RDONLY | O_CLOEXEC);
}

// Returns the length read, or -errno. A controller reset replaces the debugfs
// files, so a descriptor that fails is reopened on the next read.
static ssize_t source_read(struct source *source, char *buffer, size_t size) {
  size_t used = 0;
  buffer[0] = '\0';
  if (source->fd < 0)
    source->fd = open(source->path, O_RDONLY | O_CLOEXEC);
  if (source->fd < 0)
    return -errno;
  while (used < size - 1) {
    ssize_t got =
        pread(source->fd, buffer + used, size - 1 - used, (off_t)used);
    if (got < 0) {
      int error = errno;
      if (error != EINTR) {
        close(source->fd);
        source->fd = -1;
      }
      buffer[used] = '\0';
      return -error;
    }
    if (got == 0)
      break;
    used += (size_t)got;
  }
  buffer[used] = '\0';
  return (ssize_t)used;
}

static void one_line(char *value) {
  size_t length = strlen(value);
  while (length && (value[length - 1] == '\n' || value[length - 1] == ' '))
    value[--length] = '\0';
  size_t start = strspn(value, " ");
  memmove(value, value + start, length - start + 1);
}

static void track(struct tracker *tracker, bool outstanding,
                  unsigned long long progress, double now) {
  if (!outstanding || !tracker->outstanding || progress != tracker->progress)
    tracker->since = now;
  tracker->outstanding = outstanding;
  tracker->progress = progress;
}

// The two in-flight counts differ: `stat` counts a request from submission,
// while `inflight` on an NVMe disk counts it only once the driver has started
// it. A request held in the block layer shows up in `stat` alone, and only for
// the partition it was sent to, never for the whole disk.
static void poll_device(struct tracker *device, double now) {
  unsigned long long f[17] = {0}, reads = 0, writes = 0;
  source_read(&device->stat, device->stat_text, sizeof(device->stat_text));
  source_read(&device->inflight, device->inflight_text,
              sizeof(device->inflight_text));
  one_line(device->stat_text);
  one_line(device->inflight_text);
  char *cursor = device->stat_text;
  for (int i = 0; i < 17; i++)
    f[i] = strtoull(cursor, &cursor, 10);
  sscanf(device->inflight_text, "%llu %llu", &reads, &writes);
  track(device, f[8] || reads || writes, f[0] + f[4] + f[11] + f[15], now);
  if (device == &devices[0])
    flushes.progress_now = f[15];
  else if (!device->stacked)
    flushes.waiting_now |= f[8] > 0;
}

// Reads can keep completing while a flush waits, and then no device looks
// stalled. The recorder syncs every ten seconds, so a disk with requests
// outstanding that completes no flush for longer than that has one stuck.
static void poll_flushes(double now) {
  track(&flushes, flushes.waiting_now, flushes.progress_now, now);
  flushes.waiting_now = false;
}

// The disk can keep completing other requests while one flush is lost. The
// journal thread then sleeps in one place: state D with no context switch.
static void poll_task(struct tracker *task, double now) {
  source_read(&task->stat, text, sizeof(text));
  const char *state = strstr(text, "\nState:\t");
  const char *switches = strstr(text, "\nvoluntary_ctxt_switches:");
  bool blocked = state && switches && state[8] == 'D';
  track(task, blocked, blocked ? strtoull(switches + 25, NULL, 10) : 0, now);
}

static bool stalled(const struct tracker *tracker, double now) {
  double limit = stall_seconds * (tracker == &flushes ? FLUSH_PATIENCE : 1);
  return tracker->outstanding && now - tracker->since >= limit;
}

// `kick` restarts the work that issues queued flushes, on the CPU running this
// process, and `run` looks for requests no queue run has picked up. Trying them
// one at a time shows which of the two was missed.
static void kick_queue(unsigned attempt, double began, double now) {
  const char *command = attempt % 2 ? "run" : "kick";
  if (queue_control.fd < 0)
    queue_control.fd = open(queue_control.path, O_WRONLY | O_CLOEXEC);
  ssize_t wrote = queue_control.fd < 0
                      ? -1
                      : pwrite(queue_control.fd, command, strlen(command), 0);
  if (capture >= 0) {
    put("queue: %s t=+%.1fs %s\n", command, now - began,
        wrote < 0 ? strerror(errno) : "sent");
    flush_out();
  }
}

// Request structures are reused, so an age is certain only up to the
// no_progress time of the device; past that it is an upper bound.
static double first_seen(unsigned long long request, double now) {
  struct seen *slot = NULL;
  for (int i = 0; i < MAX_SEEN; i++) {
    bool live = seen[i].sample && seen[i].sample + 1 >= sample_number;
    if (live && seen[i].request == request) {
      seen[i].sample = sample_number;
      return seen[i].first;
    }
    if (!live && !slot)
      slot = &seen[i];
  }
  if (slot)
    *slot = (struct seen){request, now, sample_number};
  return now;
}

static void put_list(struct list *list, ssize_t length, double now) {
  const char *name = strstr(list->source.path, disk);
  name = name ? name + strlen(disk) + 1 : list->source.path;
  bool requests = strcmp(list->label, "state") != 0;
  size_t start = out_used;
  int total = 0, shown = 0;
  if (!requests) {
    one_line(text);
    if (text[0])
      put("%s: %s\n", name, text);
    return;
  }
  for (char *line = text, *end; *line; line = end) {
    end = strchrnul(line, '\n');
    if (*end)
      *end++ = '\0';
    if (!strchr(line, '{'))
      continue;
    total++;
    double age = now - first_seen(strtoull(line, NULL, 16), now);
    if (out_used - start < LIST_BYTES && out_used < SAMPLE_BYTES) {
      put("%s: seen=%.1fs %s\n", name, age, line);
      shown++;
    }
  }
  if (shown < total || length >= (ssize_t)sizeof(text) - 1)
    put("%s: shown=%d of %s%d requests\n", name, shown,
        length >= (ssize_t)sizeof(text) - 1 ? "at least " : "", total);
}

static void put_lists(double now) {
  const struct itimerval on = {{1, 0}, {1, 0}}, off = {{0, 0}, {0, 0}};
  int read = 0, empty = 0, failed = 0, skipped = 0;
  bool lock_held = false;
  for (int i = 0; i < list_count; i++) {
    struct list *list = &lists[i];
    if (list->takes_lock && lock_held) {
      skipped++;
      continue;
    }
    if (list->takes_lock) {
      // `busy` waits for the queue's elevator lock, which a stuck reset can
      // hold. The wait is interruptible, so a signal gets the sampler out.
      flush_out();
      setitimer(ITIMER_REAL, &on, NULL);
    }
    ssize_t length = source_read(&list->source, text, sizeof(text));
    if (list->takes_lock)
      setitimer(ITIMER_REAL, &off, NULL);
    if (length < 0) {
      failed++;
      lock_held = length == -EINTR;
      continue;
    }
    read++;
    size_t before = out_used;
    put_list(list, length, now);
    empty += out_used == before;
  }
  put("debugfs: read=%d empty=%d failed=%d skipped=%d%s\n", read, empty, failed,
      skipped, lock_held ? " (busy timed out on the queue lock)" : "");
}

static ssize_t read_once(const char *pid, const char *name, char *buffer,
                         size_t size) {
  struct source source;
  source_open(&source, "%s/%s/%s", proc_root, pid, name);
  ssize_t length = source.fd < 0 ? -1 : source_read(&source, buffer, size);
  if (source.fd >= 0)
    close(source.fd);
  return length;
}

// dm-crypt's own threads, and every worker of the high-priority pools: those
// issue flushes, and one that never yields holds up the rest on its CPU.
static bool is_io_thread(const char *name) {
  if (strncmp(name, "dmcrypt_write", 13) == 0)
    return true;
  if (strncmp(name, "kworker/", 8) != 0)
    return false;
  size_t id = strcspn(name, "+-");
  return (id > 8 && name[id - 1] == 'H') || strstr(name, "kcryptd") ||
         strstr(name, "kblockd") || strstr(name, "kdmflush");
}

// Requests can wait in dm-crypt or for a kernel worker before the SSD's queue
// sees them. These threads come and go, so each sample looks for them again.
// Only their own files are read past `comm`: a user process can hold locks that
// its other files need.
static void put_io_threads(void) {
  size_t start = out_used;
  int idle = 0;
  if (!processes)
    return;
  rewinddir(processes);
  for (struct dirent *entry; (entry = readdir(processes));) {
    char name[128];
    if (entry->d_name[0] < '1' || entry->d_name[0] > '9' ||
        read_once(entry->d_name, "comm", name, sizeof(name)) <= 0)
      continue;
    one_line(name);
    if (!is_io_thread(name))
      continue;
    if (out_used - start > THREAD_BYTES) {
      put("thread more: not shown\n");
      break;
    }
    read_once(entry->d_name, "status", text, sizeof(text));
    const char *state = strstr(text, "\nState:\t");
    if (state && state[8] == 'I') {
      idle++;
      continue;
    }
    put("thread %s: state=%c wait=", name, state ? state[8] : '?');
    // One line per thread, innermost function first and without addresses.
    int frames = 0;
    if (read_once(entry->d_name, "stack", text, sizeof(text)) > 0)
      for (char *frame = strstr(text, "] "); frame && frames < 12;
           frame = strstr(frame, "] ")) {
        frame += 2;
        put("%s%.*s", frames++ ? "<" : "", (int)strcspn(frame, "+ \n"), frame);
      }
    put("%s\n", frames ? "" : "-");
  }
  put("threads: idle=%d\n", idle);
}

static void put_sample(const char *event, double began, double now) {
  char stamp[32];
  sample_number++;
  utc(stamp, sizeof(stamp), "%FT%TZ");
  put("== %s mono=%.3f t=+%.1fs event=%s\n", stamp, now, now - began, event);
  for (int i = 0; i < device_count; i++) {
    struct tracker *device = &devices[i];
    put("%s: no_progress=%.1fs inflight=[%s] stat=[%s]\n", device->name,
        device->outstanding ? now - device->since : 0.0, device->inflight_text,
        device->stat_text);
  }
  put("flushes: no_progress=%.1fs completed=%llu\n",
      flushes.outstanding ? now - flushes.since : 0.0, flushes.progress);
  if (source_read(&pressure, text, sizeof(text)) > 0)
    put("pressure/io:\n%s", text);
  if (source_read(&memory_pressure, text, sizeof(text)) > 0)
    put("pressure/memory:\n%s", text);
  if (source_read(&cpu_pressure, text, sizeof(text)) > 0)
    put("pressure/cpu:\n%s", text);
  if (source_read(&meminfo, text, sizeof(text)) > 0)
    put("%s", text);
  for (int i = 0; i < task_count; i++) {
    struct tracker *task = &tasks[i];
    put("%s: blocked=%.1fs\n", task->name,
        task->outstanding ? now - task->since : 0.0);
    if (task->outstanding && source_read(&task->stack, text, sizeof(text)) > 0)
      put("%.4096s", text);
  }
  put_io_threads();
  flush_out();
  if (capture_bytes < DETAIL_BYTES)
    put_lists(now);
  flush_out();
}

static void begin_capture(double now) {
  char pattern[512], stamp[32];
  glob_t pending = {0};
  snprintf(pattern, sizeof(pattern), "%s/stall-*.log", run_dir);
  glob(pattern, GLOB_NOSORT, NULL, &pending);
  size_t count = pending.gl_pathc;
  globfree(&pending);
  if (count >= MAX_PENDING) {
    dropped++;
    return;
  }
  utc(stamp, sizeof(stamp), "%Y%m%dT%H%M%SZ");
  snprintf(final_path, sizeof(final_path), "%s/stall-%s.log", run_dir, stamp);
  snprintf(partial_path, sizeof(partial_path), "%s/stall-%s.partial", run_dir,
           stamp);
  capture = open(partial_path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (capture < 0) {
    dropped++;
    return;
  }
  capture_bytes = 0;
  put("# disk=%s threshold=%.1fs memory_locked=%d io_flusher=%d "
      "debugfs_files=%d dropped_captures=%u\n",
      disk, stall_seconds, memory_locked, io_flusher, list_count, dropped);
  put_sample("stall", now, now);
}

static void end_capture(void) {
  close(capture);
  capture = -1;
  rename(partial_path, final_path);
}

static void add_device(const char *name, bool stacked) {
  if (device_count == MAX_DEVICES)
    return;
  struct tracker *device = &devices[device_count++];
  const char *partition = strchr(name, '/');
  snprintf(device->name, sizeof(device->name), "%s",
           partition ? partition + 1 : name);
  device->stacked = stacked;
  source_open(&device->stat, "%s/block/%s/stat", sys_root, name);
  source_open(&device->inflight, "%s/block/%s/inflight", sys_root, name);
}

static void find_dm_devices(void) {
  char pattern[512];
  glob_t found = {0};
  snprintf(pattern, sizeof(pattern), "%s/block/dm-*/slaves/%s*", sys_root,
           disk);
  glob(pattern, 0, NULL, &found);
  for (size_t i = 0; i < found.gl_pathc; i++) {
    char *name = found.gl_pathv[i] + strlen(sys_root) + strlen("/block/");
    const char *slave = strrchr(name, '/') + 1;
    if (strcmp(slave, disk) != 0) {
      char partition[128];
      snprintf(partition, sizeof(partition), "%s/%s", disk, slave);
      add_device(partition, false);
    }
    *strchr(name, '/') = '\0';
    add_device(name, true);
  }
  globfree(&found);
}

static void find_journal_tasks(void) {
  char pattern[512], own[80];
  glob_t found = {0};
  snprintf(own, sizeof(own), "jbd2/%s", disk);
  snprintf(pattern, sizeof(pattern), "%s/[0-9]*/comm", proc_root);
  glob(pattern, 0, NULL, &found);
  for (size_t i = 0; i < found.gl_pathc && task_count < MAX_TASKS; i++) {
    struct source comm;
    char name[64];
    source_open(&comm, "%s", found.gl_pathv[i]);
    source_read(&comm, name, sizeof(name));
    if (comm.fd >= 0)
      close(comm.fd);
    one_line(name);
    if (strncmp(name, "jbd2/dm-", 8) != 0 &&
        strncmp(name, own, strlen(own)) != 0)
      continue;
    struct tracker *task = &tasks[task_count++];
    snprintf(task->name, sizeof(task->name), "%s", name);
    *strrchr(found.gl_pathv[i], '/') = '\0';
    source_open(&task->stat, "%s/status", found.gl_pathv[i]);
    source_open(&task->stack, "%s/stack", found.gl_pathv[i]);
  }
  globfree(&found);
}

static void find_lists(const char *tail, const char *label, bool takes_lock) {
  char pattern[512];
  glob_t found = {0};
  snprintf(pattern, sizeof(pattern), "%s/kernel/debug/block/%s/%s", sys_root,
           disk, tail);
  glob(pattern, 0, NULL, &found);
  for (size_t i = 0; i < found.gl_pathc && list_count < MAX_LISTS; i++) {
    struct list *list = &lists[list_count++];
    list->label = label;
    list->takes_lock = takes_lock;
    source_open(&list->source, "%s", found.gl_pathv[i]);
  }
  globfree(&found);
}

static const char *setting(const char *name, const char *fallback) {
  const char *value = getenv(name);
  return value && *value ? value : fallback;
}

static void catch_signal(int number, void (*handler)(int)) {
  // No SA_RESTART: a signal must interrupt a blocked read.
  struct sigaction action = {.sa_handler = handler};
  sigaction(number, &action, NULL);
}

int main(void) {
  sys_root = setting("POWER_RECORDER_SYS", "/sys");
  proc_root = setting("POWER_RECORDER_PROC", "/proc");
  run_dir = setting("POWER_RECORDER_RUN_DIR", "/run/power-recorder");
  disk = setting("POWER_RECORDER_DISK", "nvme0n1");
  // Healthy flushes take milliseconds and a loaded disk still completes some
  // request every second, while the NVMe driver acts at 30 seconds. Five
  // seconds avoids ordinary load and leaves 25 to watch before a timeout.
  stall_seconds = atol(setting("POWER_RECORDER_IO_STALL_MS", "5000")) / 1e3;
  tick_ms = atol(setting("POWER_RECORDER_IO_TICK_MS", "1000"));
  if (tick_ms < 10 || stall_seconds <= 0) {
    fprintf(stderr, "stall-sampler: invalid interval\n");
    return 2;
  }

  add_device(disk, false);
  if (devices[0].stat.fd < 0) {
    fprintf(stderr, "stall-sampler: no block device %s\n", disk);
    return 1;
  }
  find_dm_devices();
  find_journal_tasks();
  source_open(&pressure, "%s/pressure/io", proc_root);
  source_open(&memory_pressure, "%s/pressure/memory", proc_root);
  source_open(&cpu_pressure, "%s/pressure/cpu", proc_root);
  source_open(&meminfo, "%s/meminfo", proc_root);
  processes = opendir(proc_root);
  snprintf(queue_control.path, sizeof(queue_control.path),
           "%s/kernel/debug/block/%s/state", sys_root, disk);
  queue_control.fd = open(queue_control.path, O_WRONLY | O_CLOEXEC);
  find_lists("requeue_list", "requests", false);
  find_lists("hctx*/dispatch", "requests", false);
  // With no IO scheduler, requests wait here before reaching `dispatch`.
  find_lists("hctx*/cpu*/*_rq_list", "requests", false);
  find_lists("hctx*/state", "state", false);
  // Write throttling holds a request before any of the lists above see it.
  find_lists("rqos/wbt/*", "state", false);
  find_lists("hctx*/busy", "requests", true);

  catch_signal(SIGTERM, on_stop);
  catch_signal(SIGINT, on_stop);
  catch_signal(SIGALRM, on_alarm);
  memory_locked = mlockall(MCL_CURRENT | MCL_FUTURE) == 0;
  // Keeps the kernel from waiting on disk writeback to free memory for us.
  io_flusher = prctl(PR_SET_IO_FLUSHER, 1, 0, 0, 0) == 0;
  fprintf(stderr,
          "stall-sampler: devices=%d journals=%d debugfs_files=%d "
          "memory_locked=%d io_flusher=%d\n",
          device_count, task_count, list_count, memory_locked, io_flusher);

  const struct timespec tick = {tick_ms / 1000, tick_ms % 1000 * 1000000};
  double began = 0, stall_began = 0;
  unsigned ticks = 0, stall_ticks = 0;
  bool was_stalled = false;
  while (!stopping) {
    double now = now_monotonic();
    bool is_stalled = false;
    for (int i = 0; i < device_count; i++) {
      poll_device(&devices[i], now);
      is_stalled |= stalled(&devices[i], now);
    }
    for (int i = 0; i < task_count; i++) {
      poll_task(&tasks[i], now);
      is_stalled |= stalled(&tasks[i], now);
    }
    poll_flushes(now);
    is_stalled |= stalled(&flushes, now);

    if (capture < 0) {
      if (is_stalled && !was_stalled) {
        began = now;
        ticks = 0;
        begin_capture(now);
      }
    } else {
      ticks++;
      bool due = ticks < FAST_SAMPLES || ticks % SLOW_EVERY == 0;
      if (!is_stalled) {
        // Hand over at once: the disk may work only briefly before a reset.
        put_sample("recovered", began, now);
        end_capture();
      } else if (due && capture_bytes < FILE_BYTES) {
        put_sample("sample", began, now);
      }
    }
    // After the sample, so that the capture shows the queue as it was. A stall
    // with no room for a capture is kicked as well.
    if (is_stalled && !was_stalled) {
      stall_ticks = 0;
      stall_began = now;
    } else if (is_stalled) {
      stall_ticks++;
      if (stall_ticks % SLOW_EVERY == KICK_AFTER)
        kick_queue(stall_ticks / SLOW_EVERY, stall_began, now);
    }
    was_stalled = is_stalled;
    nanosleep(&tick, NULL);
  }
  if (capture >= 0)
    end_capture();
  return 0;
}
