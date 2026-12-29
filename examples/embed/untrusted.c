/* Running a script this program does not trust: a restricted handle, a heap limit, a step limit, and a
 * thread that cancels the run when it has taken too long. */

#include "slate.h"
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

/* One run being watched. */
struct watch {
    slate_vm *vm;
    int seconds;
    int over;
    pthread_mutex_t lock;
    pthread_cond_t ended;
};

/* Wait for the run to end, and cancel it if it has not in time. */
static void *watch_run(void *arg) {
    struct watch *w = arg;
    struct timespec until;
    int late = 0;

    clock_gettime(CLOCK_REALTIME, &until);
    until.tv_sec += w->seconds;

    pthread_mutex_lock(&w->lock);

    while (!w->over && !late)
        late = pthread_cond_timedwait(&w->ended, &w->lock, &until) != 0;

    if (!w->over) slate_cancel(w->vm);

    pthread_mutex_unlock(&w->lock);
    return NULL;
}

/* Everything the script prints arrives here. A real host would also count it. */
static void heard(const uint8_t *line, size_t len, uint8_t *user) {
    (void)user;
    printf("script: %.*s\n", (int)len, (const char *)line);
}

/* Run one script in an interpreter of its own, for at most `seconds`, and say how it ended. */
static int32_t run_untrusted(const char *text, int seconds) {
    slate_vm *vm = slate_new_restricted(16 * 1024 * 1024);

    if (vm == NULL) return -1;

    slate_deny(vm, (uint8_t *)"slate:time", 10); /* it has no business knowing the time */
    slate_seed(vm, 42);                          /* and `random()` is to be the same every run */
    slate_on_output(vm, heard, NULL);
    slate_set_step_limit(vm, 5000000);

    struct watch w = { vm, seconds, 0, PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER };
    pthread_t watcher;

    if (pthread_create(&watcher, NULL, watch_run, &w) != 0) {
        slate_free(vm);
        return -1;
    }

    slate_eval(vm, (uint8_t *)text, strlen(text), (uint8_t *)"script.sl", 9);

    pthread_mutex_lock(&w.lock);
    w.over = 1;
    pthread_cond_signal(&w.ended);
    pthread_mutex_unlock(&w.lock);
    pthread_join(watcher, NULL); /* before the free: a cancel may not race it */

    int32_t outcome = slate_outcome(vm);

    if (outcome != SLATE_OUTCOME_FINISHED) fprintf(stderr, "%s", (const char *)slate_error(vm));

    slate_free(vm);
    return outcome;
}

static const char *named(int32_t outcome) {
    if (outcome == SLATE_OUTCOME_FINISHED) return "finished";
    if (outcome == SLATE_OUTCOME_FAILED) return "failed";
    if (outcome == SLATE_OUTCOME_STEP_LIMIT) return "too many steps";
    if (outcome == SLATE_OUTCOME_CANCELLED) return "took too long";
    if (outcome == SLATE_OUTCOME_OUT_OF_MEMORY) return "too much memory";
    return "did not run";
}

int main(void) {
    printf("%s\n", named(run_untrusted("print([1, 2, 3].map(n -> n * n).sum())", 5)));
    printf("%s\n", named(run_untrusted("import { readFileSync } from slate:fs\nprint(readFileSync(\"/etc/passwd\"))", 5)));
    printf("%s\n", named(run_untrusted("while true\n    1", 5)));
    printf("%s\n", named(run_untrusted("await sleep(1000000)", 1)));
    printf("%s\n", named(run_untrusted("val held = []\nwhile true\n    held.push(\"x\".repeat(100000) + string(held.length))", 5)));
    return 0;
}
