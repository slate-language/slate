---
title: Embedding
weight: 230
---

# Embedding

slate inside a C program: the interpreter as a static archive with a header, so a program with a
`main` of its own can run slate programs, call the functions they define, and hand them C functions
to call back.

## The archive and the header

One command builds both, from a clone of slate:

```sh
sysl build-c . -o libslate.a
```

It writes `libslate.a` and, beside it, the header `libslate.a.h` (`--header <path>` puts the header
somewhere else). It also prints, on standard error, the
libraries the archive still needs — the ones an `@link` names, and the ones slate's packages find
through pkg-config:

```text
sysl: link this against: uv, lmdb, nghttp2, ssl, crypto, sqlite3, m
sysl: and against what the packages require, which pkg-config answers for: pkg-config --libs libbrotlidec libbrotlienc hiredis libuv libwebp lmdb libnghttp2 libcrypto libssl sqlite3 libzstd
```

Link against exactly those, each `@link` name as a `-l` and the pkg-config modules through
`pkg-config`:

```sh
clang main.c -I. libslate.a -luv -llmdb -lnghttp2 -lssl -lcrypto -lsqlite3 -lm $(pkg-config --libs libbrotlidec libbrotlienc hiredis libuv libwebp lmdb libnghttp2 libcrypto libssl sqlite3 libzstd) -o main
```

The lists above are those of a build with every default feature on; read them off your own build
rather than off this page, since a build with fewer features names fewer libraries. A host that wants no
OpenSSL builds with `--no-default-features` and names the features it does want, leaving out `tls`.

The archive is native objects, so any C toolchain links it: gcc or clang, with GNU ld, lld or the
macOS linker, and nothing added to the line above. A host that links with clang and lld and wants
link-time optimisation across the boundary can ask for the bitcode form with
`sysl build-c . --lto thin -o libslate.a` (or `--lto full`); `build-c` then also prints
`sysl: this archive is LLVM bitcode: link it with clang and lld (-fuse-ld=lld), or with a linker that carries LLVM's plugin`,
and that link takes `-fuse-ld=lld` (Apple's clang links it without).
`examples/embed/` in the repository is a whole program built this way, and
`scripts/embed-check.sh` builds, links and runs it.

## The smallest program

```c
#include <stdio.h>
#include <string.h>

#include "libslate.a.h"

int main(void) {
    slate_vm *vm = slate_new(0);
    const char *program = "print(\"hello\")";

    int32_t status = slate_eval(vm, (uint8_t *)program, strlen(program), (uint8_t *)"hello.sl", 8);

    if (slate_error_len(vm) > 0)
        fprintf(stderr, "%s\n", slate_error(vm));

    slate_free(vm);
    return status;
}
```

The program it runs is an ordinary slate program, and prints what it would print from a file:

```slate
print("hello")
```

```output
hello
```

```c
uint8_t * slate_version(void);
slate_vm * slate_new(size_t heap_bytes);
void slate_free(slate_vm * h);
int32_t slate_eval(slate_vm * h, uint8_t * text, size_t len, uint8_t * name, size_t name_len);
uint8_t * slate_error(slate_vm * h);
size_t slate_error_len(slate_vm * h);
```

- `slate_version` is what `slate --version` answers, NUL-terminated, good for the life of the process.
- `slate_new` makes an interpreter with a heap and an event loop of its own. `heap_bytes` of `0`
  takes the size `slate` itself uses. It answers null where 64 handles are already live, where the
  system has no such heap to give, and where `heap_bytes` is too small for any program to start in
  (under 256 KiB).
- `slate_free` gives everything back — the heap, with every finalizer run, and the loop. A pointer
  it never handed out, or one already freed, is ignored.
- `slate_eval` takes the program as a pointer and a length, and `name` is what a diagnostic quotes as
  the file. It answers `0` where the program ran to the end, what it passed to `exit`, or `1` where
  slate refused it or it faulted.

## The session

**Every `slate_eval` on one handle runs in one session**, as a REPL does, or Lua's `luaL_dostring`
on one state: what an earlier call bound at its top level — a function, a `val`, a class, an import —
a later call can use, and what the later call binds joins it. So a C program that evaluates

```slate
double(n) = n * 2
```

and then, in a second call,

```slate
print(double(21))
```

gets the same answer the two written as one file get:

```slate
double(n) = n * 2
print(double(21))
```

```output
42
```

- **A call slate refuses changes nothing.** Its diagnostic is in `slate_error`, and the session is as
  it was before the call.
- **A call that faults keeps what it bound before the fault.**
- **Two handles share nothing.** A name bound on one is not defined on the other.
- **An actor may be declared in any call, or in a file one imports, and spawned from any later one.** It
  sees what every call on the handle has *declared* by the time it is spawned, as though they were one
  file: a function, a class, a type, an import, and the latest of two under one name. It does not see a
  top-level `val` or `var`, nor a function the host registered, which is the rule
  [an entry file](actor.md) has in a program of its own. An actor whose name a later call declares again
  is still the one it was. Each spawn reads all of those declarations again, on the actor's thread.
- **`slate_error` is the last call's diagnostic**, NUL-terminated, and `slate_error_len` its length.
  It is empty where the call ran, and the pointer is good until the next call on the handle.
  Diagnostics never go anywhere else.
- **What a program prints goes to standard output as it prints it**, exactly as `slate <file>` would
  — unless the handle has an output function (below). A C program that also prints should `fflush`
  its own output before each call, or the two come out of order.

## Values

A value C holds is a **handle**: a `slate_value`, a typedef of `uint64_t`; 0 is never a handle. It
names a slot in a table the interpreter keeps. The collector walks that table, so a value stays alive
for exactly as long as C holds its handle, across any number of calls that collect, and C can read
`0` as "none".

```c
typedef uint64_t slate_value;

slate_value slate_int(slate_vm * h, int64_t n);
slate_value slate_real(slate_vm * h, double x);
slate_value slate_bool(slate_vm * h, int32_t b);
slate_value slate_null(slate_vm * h);
slate_value slate_string(slate_vm * h, uint8_t * p, size_t len);
slate_value slate_array(slate_vm * h);
int32_t slate_push(slate_vm * h, slate_value array, slate_value v);
slate_value slate_object(slate_vm * h);
int32_t slate_set(slate_vm * h, slate_value object, uint8_t * key, size_t key_len, slate_value v);
void slate_release(slate_vm * h, slate_value v);
```

```c
int32_t slate_kind(slate_vm * h, slate_value v);
int64_t slate_to_int(slate_vm * h, slate_value v);
double slate_to_real(slate_vm * h, slate_value v);
int32_t slate_to_bool(slate_vm * h, slate_value v);
const uint8_t * slate_string_ptr(slate_vm * h, slate_value v);
size_t slate_string_len(slate_vm * h, slate_value v);
size_t slate_len(slate_vm * h, slate_value array);
slate_value slate_at(slate_vm * h, slate_value array, size_t i);
slate_value slate_get(slate_vm * h, slate_value object, uint8_t * key, size_t key_len);
uint8_t * slate_show(slate_vm * h, slate_value v);
size_t slate_show_len(slate_vm * h);
```

- **Every handle is yours until `slate_release`**, including the new ones `slate_at`, `slate_get`,
  `slate_global` and `slate_call` answer. A released slot is taken by the next value made, so a host
  that releases what it is done with holds a table no bigger than it ever needed. `slate_free` gives
  the whole table back.
- **A handle belongs to the `slate_vm` that made it.** Handed to another, it names whatever that one
  keeps at the same slot, and nothing can tell the difference — as with a pointer.
- `slate_string` copies its bytes. `slate_string_ptr` points at the string's own UTF-8 bytes, **not
  terminated**, `slate_string_len` of them, good for as long as the handle is held: a slate string
  never changes and the heap never moves an object. Anything that is not a string answers an empty one.
- `slate_to_int` truncates a real toward zero and answers `0` for anything else; `slate_to_real`
  converts an integer and answers `0.0` for anything else; `slate_to_bool` is slate's truthiness, so
  `0`, `""` and `null` are `0`.
- `slate_push` and `slate_set` answer `0`, or `1` where the target is not an array or an object, is
  frozen, or the value is not a live handle.
- `slate_get` answers `0` for a key the object does not have.
- `slate_show` is the value as `print` writes it, NUL-terminated, in one buffer per handle that the
  next `slate_show` replaces; `slate_show_len` is its length.

`slate_kind` answers:

| kind | value |
|---|---|
| `0` | `null` |
| `1` | a bool |
| `2` | an integer |
| `3` | a real |
| `4` | a string |
| `5` | an array |
| `6` | an object, a class instance included |
| `7` | a function — a builtin and a host function included |
| `8` | anything else |
| `-1` | `0`, or a handle already released |

## Calling slate from C

```c
slate_value slate_global(slate_vm * h, uint8_t * name, size_t name_len);
int32_t slate_call(slate_vm * h, slate_value f, slate_value * argv, size_t argc, slate_value * out);
```

`slate_global` answers a handle to what a top-level name of the session holds — something a
`slate_eval` defined, or a builtin — and `0` where nothing by that name is defined.

`slate_call` calls `f` with `argc` handles from `argv`, writes a handle to the answer at `out`, and
answers `0`. Where the call faults, or `f` is not something that can be called, it answers `1`,
leaves `*out` as `0`, and `slate_error` has the diagnostic, naming the file and line the fault
happened at.

```c
slate_value twice = slate_global(vm, (uint8_t *)"double", 6);
slate_value args[] = { slate_int(vm, 21) };
slate_value answer = 0;

if (slate_call(vm, twice, args, 1, &answer) == 0)
    printf("%lld\n", (long long)slate_to_int(vm, answer));

slate_release(vm, answer);
slate_release(vm, args[0]);
slate_release(vm, twice);
```

**An `async` function is run to its answer.** In the default loop mode `slate_call` goes through
every `await`, then drains the loop as it is drained after a program, so what C reads at `out` is the
value the function returned and never a promise.

## Calling C from slate

```c
int32_t slate_register(slate_vm * h, uint8_t * name, size_t name_len, slate_value (*f)(slate_vm *, slate_value *, size_t, uint8_t *), uint8_t * user);
void slate_on_output(slate_vm * h, void (*f)(const uint8_t *, size_t, uint8_t *), uint8_t * user);
```

The header spells the two callbacks as raw function-pointer types. Named, they are

```c
typedef slate_value (*slate_host_fn)(slate_vm *vm, slate_value *argv, size_t argc, uint8_t *user);
typedef void (*slate_output_fn)(const uint8_t *bytes, size_t len, uint8_t *user);
```

`slate_register` binds `name` to a C function for every later program on that handle — and no other —
which can call it like any function, as can each `.sl` file the program imports. It answers `0`, or `1` with `slate_error`
set where `name` is not a name a program could write, or `f` is null.

```c
static slate_value host_add(slate_vm *vm, slate_value *argv, size_t argc, uint8_t *user) {
    int64_t sum = 0;

    for (size_t i = 0; i < argc; i++)
        sum += slate_to_int(vm, argv[i]);

    return slate_int(vm, sum);
}

slate_register(vm, (uint8_t *)"host_add", 8, host_add, NULL);
```

after which a program on `vm` may write `print(host_add(40, 2))`.

- **It is handed a handle per argument, as many as the call wrote.** A C function declares no count
  and slate's calls are JavaScript's, so nothing is refused for being too few or too many. The
  argument handles are slate's: read them, and do not release them.
- **It answers a handle, or `0` for `null`.** slate takes the handle over, reads the value and
  releases the slot, so answer one you just made or one of the arguments. A handle already released
  faults in the calling program, with a sentence naming the host function.
- **Registering a name again replaces it**, as Lua's `lua_register` does; a value a program already
  took keeps calling the function it was. A name slate has is replaced the same way, `sleep` or
  `setTimeout` among them, in programs and in the files they import. Slate's own modules go on using
  slate's.
- **A program or a file that binds the name itself means its own**, until the name is registered again:
  that replaces what a program bound, and never what an imported file did.
- **An actor has none of them.** What it calls by the name of one faults, or is slate's own function of
  that name.
- **It may call back into slate.** `slate_call` from inside a host function runs on the machine
  already running, so C → slate → C → slate works to any depth. `slate_eval` there is refused, a
  program being a whole run of its own, and so is `slate_pump`.
- A host function prints as `<host name>`, and `slate_kind` calls it `7`. `user` is whatever was
  handed to `slate_register`, untouched.

`slate_on_output` sends every line a program on that handle prints to `f`, without the newline,
with the `user` pointer beside it — from `slate_eval` and from a function `slate_call` runs alike —
instead of to standard output. The bytes are good for the length of the call. `f` null puts standard
output back. It runs while the program that printed is still running, so what a host function may do it
may do: `slate_call` works from inside it, and `slate_eval` and `slate_pump` are refused.

`f` is called for what [an actor](actor.md) prints as well, always on the thread that is using the
handle: inside the `slate_eval`, `slate_call`, `slate_pump` or `slate_run_until_idle` that is running.

## The event loop

```c
void slate_set_manual_loop(slate_vm * h, int32_t manual);
int32_t slate_pump(slate_vm * h);
int32_t slate_run_until_idle(slate_vm * h);
int32_t slate_loop_fd(slate_vm * h);
int32_t slate_loop_timeout(slate_vm * h);
```

Every handle has an event loop of its own, and there are two ways to turn it.

- **slate turns it — the default, and right for a script host.** `slate_eval` and `slate_call` drain
  the loop before they return, so every timer a program armed has fired, every socket has closed and
  every `await` has settled by the time C sees the status.
- **The host turns it — right for a GUI or a server with a main loop of its own.** After
  `slate_set_manual_loop(vm, 1)`, `slate_eval` and `slate_call` run to the first suspension and
  return with the rest still pending. `slate_eval` answers the status it always does; `slate_call`
  answers the value where it has one, and for an `async` function still waiting, the promise itself —
  a handle `slate_kind` calls `8`. `slate_set_manual_loop(vm, 0)` puts the default back. The change
  takes effect at the next call, and what is already pending stays pending.

`slate_pump` runs one turn of the loop without waiting: the callbacks already due, then what they
resumed. It answers `1` while work is still outstanding, `0` once the loop is idle, and `-1` where a
callback faulted or a promise was rejected with nothing awaiting it, with `slate_error` saying so —
each reported once, the next pump carrying on. It works in either mode. `slate_run_until_idle` is the
whole drain in one call, as `slate_eval` would have done it, and answers `0` or `-1` the same way.

A host with a `poll`, `kqueue` or `epoll` loop adds `slate_loop_fd` to it, waits at most
`slate_loop_timeout` milliseconds, then pumps. The timeout is `-1` where only the descriptor can wake
the loop, as with a listening socket and no timer, and `0` where something is due now — and also where
nothing at all is pending, which `slate_pump` answering `0` tells apart.

```c
slate_set_manual_loop(vm, 1);
slate_eval(vm, (uint8_t *)program, strlen(program), (uint8_t *)"timer.sl", 8);

while (slate_pump(vm) == 1)
    usleep(2000);
```

Here a short sleep stands in for the `poll`.

- **Two handles never share a loop**, so pumping one runs nothing of the other's.
- **`slate_free` closes whatever a manual-mode handle left pending**, and ends its actors.
- **A program that `await`s at its own top level is still settled before `slate_eval` returns**, in
  either mode — the rule that gives an imported file's exports before its importer reads them.

## Stopping a run

```c
void slate_set_step_limit(slate_vm * h, uint64_t n);
void slate_cancel(slate_vm * h);
int32_t slate_outcome(slate_vm * h);
```

A program that never ends, or that takes longer than you will give it, is the host's to stop, and there
are two ways: a limit set beforehand, and a cancel from another thread.

`slate_set_step_limit(vm, n)` allows each `slate_eval`, `slate_call`, `slate_pump` and
`slate_run_until_idle` at most `n` steps, counted afresh for each. `0` is no limit, and is what a new
handle has. **A step is one turn of a loop or one call**, and a builtin asked for a lot of work takes as
many as that work is worth, before it does it.

- **The count is exact.** One version of slate, one program and one limit stop at the same place every
  time, whatever the machine, the time it takes or the heap it has. A program that waits is counted the
  same, though what arrives from outside it, and in which order, is not slate's to fix.
- **A call made from inside a host function is part of the run it is inside**, and spends that run's
  steps.
- **How long a step takes depends on the machine**: a few million are a fraction of a second on most.
  Run the longest program you mean to allow under a few limits and set it well above the one it needs.

`slate_cancel(vm)` ends the run a handle is making. **It may be called from any thread**, and is the one
function that may be while another thread is inside a call on the same handle. It wakes a program that is
waiting — in a long `sleep`, on a socket, for a promise nobody will settle — and it reaches every actor
the handle has, one that is still being made and one an actor spawned among them.

- **A cancel that arrives while nothing is running stops the next run and is then spent**: that run
  answers as a cancelled one without starting, and the one after it is an ordinary run. So a cancel that
  comes just before the call it was meant for still stops it, and one that comes just after the end
  stops the next. A host that wants neither says which run it means with a lock of its own.
- **A builtin already at work is not interrupted**: the cancel is seen when it has finished.
- **`slate_free` ends an actor itself**, so a handle whose actor is in a loop that never ends is freed
  without a cancel. It waits for the actor's thread, which stops where a cancelled run would.
- **`slate_free` is not to be raced.** A handle is freed once every thread that might cancel it has
  finished with it.

```c
void *deadline(void *vm) {
    sleep(2);
    slate_cancel(vm);
    return NULL;
}
```

A stopped `slate_eval` or `slate_call` answers `1`, a stopped `slate_pump` or `slate_run_until_idle`
answers `-1`, and `slate_error` says which it was and points at the line it had reached.
`slate_outcome(vm)` answers how the last of those four calls ended:

| Constant | Value | The call |
|---|---|---|
| `SLATE_OUTCOME_FINISHED` | 0 | came to its end |
| `SLATE_OUTCOME_FAILED` | 1 | was refused, or faulted |
| `SLATE_OUTCOME_EXITED` | 2 | ended at an `exit` |
| `SLATE_OUTCOME_STEP_LIMIT` | 3 | reached its step limit |
| `SLATE_OUTCOME_CANCELLED` | 4 | was cancelled |
| `SLATE_OUTCOME_OUT_OF_MEMORY` | 5 | ran out of memory |

**The program cannot catch a stop.** It passes every `catch` and every `assertFaults`, it rejects no
promise, and it ends a `toString`, a comparator or a callback as it ends a loop. Nor is the program
given a last word: **the releases of its `using` blocks are not run**, so a file it was half way through
writing is left as it stood.

**After a step limit or a cancel the handle goes on working.** The next call runs, and finds what
earlier calls defined and what the stopped one had assigned. Everything else the stopped run began is
dropped: its timers, its sockets, its child processes, its actors and every `async` call it left
waiting, with nothing of them happening later or being reported against a later call. An open SQLite
transaction or LMDB write is rolled back and the store stays open. In manual mode this takes what an
earlier call had left pending too, the loop being one. After running out of memory the handle is spent,
as [Limits](#limits) says.

What a limit does and does not cover:

- **Charged by size**: walking, copying, sorting and comparing arrays, sets, maps and objects; building,
  searching, splitting and comparing text; ranges read into arrays; arithmetic on integers wider than 64
  bits, and writing or reading one; `parseJSON` and `toJSON`; compression; digests; images. `pbkdf2` is
  charged for its iterations and `argon2` for its memory and its passes.
- **A regular expression has a budget of its own**, which one search cannot pass, and is charged for the
  text it read; one that spends the whole budget is charged a million steps.
- **Reading the program you hand over is not charged**: parsing and checking it takes time that grows with
  its length, so bound the length of a source you did not write. A module
  [you supply](#supplying-what-a-script-imports) is charged a step for each byte.
- **An actor runs on a thread of its own, under a copy of the limit** that lasts it for its whole life,
  so a program that may spawn actors may do that much work in each.
- **Not charged**: what an SQLite query does inside the database, a synchronous file operation however
  long the file, what a child process does, and the work of a host function.

## Running a script you do not trust

```c
slate_vm * slate_new_restricted(size_t heap_bytes);
int32_t slate_allow(slate_vm * h, uint8_t * name, size_t name_len);
int32_t slate_deny(slate_vm * h, uint8_t * name, size_t name_len);
void slate_seed(slate_vm * h, uint64_t n);
```

`slate_new_restricted(heap_bytes)` makes a handle whose programs can compute anything and touch nothing:
no file, no socket, no other process, no environment, no screen, and not the process they run in. It is
restricted for good. `heap_bytes` is the limit [Limits](#limits) describes, and `0` is 64 MiB. It answers
null where `slate_new` does.

| | On from the start | Off until you allow it |
|---|---|---|
| Globals | everything a program has without an import, `random`, timers and `sleep` included | `fetch` |
| Modules | `slate:time`, `slate:regex`, `slate:url`, `slate:crypto`, `slate:jwt`, `slate:gzip`, `slate:brotli`, `slate:zstd` | every other built-in module |
| From the disk | nothing | nothing: an asset, a package and a bundle are always refused, and a `.sl` import is refused unless [you supply its source](#supplying-what-a-script-imports) |

**A module or global slate gains later is off** until slate lists it as one that only computes.

`slate_allow(vm, name, len)` lets the handle's programs have one more, named as they name it —
`slate:fs`, or `fetch` — and `slate_deny` takes one away. Both answer `0`, or `1` with `slate_error`
saying why: there is no such module, this build left it out, the handle is not restricted, or it has
already run a program. Making values and registering functions first is fine.

**Allowing a module allows what it can do**, which may be more than its name says:

- `slate:process` can start any program and end yours. A child process is not restricted.
- `slate:http` reads the files its program asks it to serve, and opens sockets. `slate:cluster` starts
  processes.
- `slate:actor` starts threads. Each actor is as restricted as the program that spawned it, and has a
  heap and a step limit of its own.

A program that asks for what it may not have fails as any program can, at the line that asked, and the
handle goes on working:

```text
error: `slate:fs` is not allowed here -- the program running this script has not allowed it
```

**What a restricted program prints goes to the function `slate_on_output` installed.** With none
installed it goes nowhere: stdout is yours.

`slate_seed(vm, n)` makes `random()` answer the same numbers for the same `n`. It works on any handle,
restricted or not, and may be called again at any time. `randomBytes` in `slate:crypto`, and the salt
`argon2` makes, are never seeded.

A whole host, which is `examples/embed/untrusted.c`. **Restriction alone bounds neither time nor
memory**, so it sets a heap limit, a step limit and a deadline as well:

```c
#include "slate.h"
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

struct watch {
    slate_vm *vm;
    int seconds;
    int over;
    pthread_mutex_t lock;
    pthread_cond_t ended;
};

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

static void heard(const uint8_t *line, size_t len, uint8_t *user) {
    (void)user;
    printf("script: %.*s\n", (int)len, (const char *)line);
}

static int32_t run_untrusted(const char *text, int seconds) {
    slate_vm *vm = slate_new_restricted(16 * 1024 * 1024);

    if (vm == NULL) return -1;

    slate_deny(vm, (uint8_t *)"slate:time", 10);
    slate_seed(vm, 42);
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

int main(void) {
    int32_t outcome = run_untrusted("print([1, 2, 3].map(n -> n * n).sum())", 5);

    printf("finished: %s\n", outcome == SLATE_OUTCOME_FINISHED ? "yes" : "no");
    return 0;
}
```

**What it does not protect you from:**

- **A bug in the interpreter, or in a C library under it.** A restricted script still reaches slate's
  parser, OpenSSL, brotli, zstd and the regular expression engine, all in your process. Where a script
  is likely to be an attack, run it in a process of its own that the operating system confines too.
- **The functions you register.** A host function runs with all your program can do; its arguments are
  the script's.
- **Time inside one builtin.** A step limit is charged before the work and a cancel is seen after it.
  One `argon2` may fill 4 GiB in all and one `pbkdf2` may run ten million rounds, a few seconds each, and
  a larger one is refused. **`argon2` runs on a thread nothing can interrupt**, so `slate_free` waits for
  one that has started.
- **Memory outside the counted heap.** The thread's stack, the text and compiled code of programs, and a
  compressor's working memory (up to about 100 MB in brotli, and 270 MB at zstd's highest levels) are not
  in `heap_bytes`. A limit on the process is the bound on those.
- **What it learns by computing.** The clock, the host's own time zone through `localZone`, and how long
  things take are all there unless you deny `slate:time`; timers cannot be denied.
- **What it prints.** Every line reaches your function, however many there are.

### Supplying what a script imports

```c
int32_t slate_sources(slate_vm * h,
                      void (*f)(slate_vm *, const uint8_t *, size_t, const uint8_t *, size_t, uint8_t *),
                      uint8_t * user);
int32_t slate_give_source(slate_vm * h, uint8_t * name, size_t name_len, uint8_t * text, size_t len);
int32_t slate_refuse_source(slate_vm * h, uint8_t * why, size_t why_len);
```

A restricted program may import `.sl` modules that you hand it. `slate_sources(vm, f, user)` installs the
function that is asked for them, by the rules of `slate_allow`: on a restricted handle, before its first
run. `f` null refuses them all again.

`f` is called as `f(vm, from, from_len, wanted, wanted_len, user)` for a quoted `.sl` import, in a program
or in a module you supplied. `from` is the name of the source the import is in, and `wanted` is the path
exactly as it is written there, unresolved. Neither is NUL-terminated, and both are good until `f`
returns. Before it does, `f` calls one of two functions:

- `slate_give_source(vm, name, name_len, text, len)` supplies the module.
- `slate_refuse_source(vm, why, why_len)` says why there is none. The import fails with that sentence, at
  its own line.

**The bytes you give stay yours.** Each function copies them before it returns, so free or reuse them at
once. Both answer `0`, or `1` with `slate_error` saying so where nothing is being asked for.

This one is from `examples/embed/sources.c`:

```c
static void library(slate_vm *vm, const uint8_t *from, size_t from_len,
                    const uint8_t *wanted, size_t len, uint8_t *user) {
    (void)from; (void)from_len; (void)user;

    if (len == 10 && memcmp(wanted, "./tools.sl", 10) == 0) {
        const char *text = "export double(n) = n * 2";

        slate_give_source(vm, (uint8_t *)"tools.sl", 8, (uint8_t *)text, strlen(text));
    } else {
        const char *why = "this program has only ./tools.sl to import";

        slate_refuse_source(vm, (uint8_t *)why, strlen(why));
    }
}
```

- **The name is the module.** Two paths you answer with one name are one module, and a diagnostic calls
  the module by it. Slate reads nothing into a name or a path: what exists, and what `./` means, are yours
  to decide.
- **A module is loaded once in a handle's life and keeps its state**, whichever programs import it. A
  source that comes with a name the handle already has is not looked at. A program slate refuses leaves no
  module behind it, so once you have put a source right it is asked for again. A module that faults while
  it loads is not run again: importing it fails on that handle from then on.
- **A name belongs to one source.** A program's own name may be answered only with that program's text, as
  a file that has been run may be imported. Any other source under it fails the import, as do an empty
  name, one that starts `slate:`, and a name or a source that is not UTF-8.
- **A module calls the functions you registered**, as the program does. In an actor it has none of them,
  so an actor cannot start where a module its file needs calls one as it loads.
- **A module is as restricted as the program**: `slate_allow` and `slate_deny` hold inside it, and a
  built-in module never reaches `f`. Modules that import each other in a circle are refused.
- **`f` is called while `slate_eval` loads the program**, before a line of it runs. It may not run
  anything on the same handle: `slate_eval`, `slate_call`, `slate_pump` and `slate_run_until_idle` fail
  inside it, and the import goes on. Another handle is free to use.
- **`f` is never called from an actor's thread.** An actor is given a copy of the modules its programs
  were answered with.
- **The limits count what is loaded.** A module takes a step for each byte of its source, in each program
  that imports it and in each actor, and holds 64 bytes of `heap_bytes` for each byte and 4 KiB beside. A
  chain of modules importing one another is refused where the thread's stack would not hold it, a few
  dozen long at least. A cancel is seen at the next import. Your function's own work is not counted.

## From a sysl program

A program written in sysl needs neither the archive nor the header. It depends on slate as a package
and holds an interpreter as it holds anything else: `dev.slatelang.slate.host` takes and answers
ordinary sysl values, and there is nothing to free.

### Depending on slate

A dependency names a checkout by its path:

```hocon
dependencies {
  slate { path = "../slate" }
}
```

- **The machine that builds it needs what building slate needs**: `pkg-config`, libuv, and the library
  behind each feature that is on. `slate { path = "../slate", default_features = false }` leaves the
  optional seven out, OpenSSL among them, and `features = [tls, lmdb]` beside it puts two back.
- **Your own manifest sets `optimization`, `lto` and `link`.** sysl reads those from the project being
  built and from no dependency.
- **The names of the C functions above are taken.** A program exporting a `slate_free` of its own is
  refused.

### A first program

```sysl
import dev.slatelang.slate.host.{HostValue, slate}

main()
    val s = slate().unwrap()

    s.eval("greet.sl", "greet(name) = \"hello, \" + name\nprint(greet(\"slate\"))").unwrap()
    println(s.call("greet", [Text("sysl")]).unwrap().as_text().unwrap())

    s.eval("broken.sl", "print(nobody)") match
        Ok(_) -> println("it ran")
        Err(why) -> println(s"${why}")
end main
```

It prints `hello, slate`, then `hello, sysl`, and then what slate says of the second program:

```text
error: `nobody` is not defined
 --> broken.sl:1:7
  |
1 | print(nobody)
  |       ^^^^^^
```

- `slate(heap_bytes)` makes an interpreter whose scripts may hold that many bytes, 256 MiB where none is
  given. It answers an `Err` with a sentence where there is no such heap to be had, or 64 are live.
- **It goes when the last reference to it does.** It stays on the thread that made it.
- `eval(name, text)` runs a whole program, through its timers and its `await`s. Programs share one
  session, so what one defines at its top level a later one and `call` can use.
- `call(name, arguments)` calls a function and answers what it answers. An `async` one's answer is what
  its promise settles to.
- **A `Failure` says how a run ended and why.** `message` is slate's own diagnostic, and `outcome` is
  `Failed`, `Exited`, `StepLimit`, `Cancelled` or `OutOfMemory`. The interpreter goes on working after
  any of them but `OutOfMemory`.
- **The parts of `message` are fields too**, for a host that shows a failure its own way. `sentence` is
  what went wrong, without the drawing: above, `` `nobody` is not defined ``. `file`, `line` and `column`
  are the place: `broken.sl`, 1 and 7. Lines and columns count from one, and a column counts characters.
  - A failure with no place has an empty `file`, and 0 for `line` and `column`. A `call` of a name nothing
    defines is one. `sentence` is never empty.
  - `file` is the name `eval` was given, or the name of the imported module the failure is in. A name is
    tidied as a path is: `./a.sl` is `a.sl`.
  - Where a program is refused for several things, `message` has them all and the parts are the first
    one's.
  - An `exit`, a step limit and a cancel have the place the run had reached, where it had begun.

### What crosses

A `HostValue` owns everything in it, and is as good after the interpreter has gone as before.

| `HostValue` | in slate |
|---|---|
| `Null`, `Bool(b)`, `Text(s)` | `null`, a boolean, a string |
| `Int(n)` | an integer that fits 64 bits |
| `Big(n)` | a wider integer |
| `Real(x)` | a real; `1.0` is one, and `1` is an integer |
| `Bytes(data)` | a byte buffer |
| `List(items)` | an array |
| `Record(fields)` | an object, its fields in the order they were written |
| `Other(ref)` | anything else: a function, a class instance, a set, a date |

```sysl
import dev.slatelang.slate.host.{HostValue, list, record, slate}

main()
    val s = slate().unwrap()

    s.eval("shop.sl", "total(order) = { of: order.name, sum: order.prices.sum() }\nadder(n) = x -> x + n").unwrap()

    val order = record([("name", Text("tea")), ("prices", list([Int(3), Real(1.5)]))])
    val answer = s.call("total", [order]).unwrap()

    println(s"${answer}")
    println(s"${answer.get("sum").unwrap().as_real().unwrap()}")

    val add = s.call("adder", [Int(10)]).unwrap().as_ref().unwrap()

    println(s"${add.show()} ${add.call([Int(5)]).unwrap()}")
end main
```

prints

```text
{of: "tea", sum: 4.5}
4.5
<function> 15
```

- `list` and `record` build the two that hold others. `as_int`, `as_real`, `as_text` and their like
  answer an `Option`, and `get(name)` a record's field; `kind()` names what a value is.
- **A `Ref` holds a value where it is.** `call` calls it, `show` prints it as slate does, and `value`
  copies it out. slate keeps the value until the last `Ref` to it goes. A `Ref` does not keep the
  interpreter: once that has gone, `call` and `value` answer a `Failure`.
- `global(name)` answers a `Ref` to whatever the session has under a name.
- **A copy is refused, in a sentence, where it could not be made**: a value that holds itself, one
  nested more than 200 deep, and one that would come to more than the whole heap once copied. The
  last can happen because an array may hold one string a thousand times.

### Functions a script may call

```sysl
import dev.slatelang.slate.host.{HostValue, slate}

main()
    val s = slate().unwrap()
    val rate = 1.2

    s.on_output(line -> println(s"script: ${line}"))
    s.define("price", args -> Ok(Real(args.real(0)? * rate))).unwrap()
    s.define("load", args -> Err(s"there is no `${args.text(0)?}`")).unwrap()

    s.eval("prices.sl", "print(price(10))\nprint(load(\"wheel\") catch e -> e.message)\nprint(price(\"ten\") catch e -> e.message)").unwrap()
end main
```

prints

```text
script: 12
script: there is no `wheel`
script: argument 1 should be a number, and is text
```

- `define(name, function)` lets every later program call the function, and the `.sl` files it imports.
  Defining a name again replaces it, and so does defining one slate has, such as `sleep`. **An `Err` is a fault at the
  line of the call**, which the script may catch.
- **A script may give a function any number of values of any kind.** `args.int(0)`, `args.text(1)` and
  their like answer an `Err` that says what was wrong, so `?` is all a function needs; `args.at(i)` is
  the value whatever it is, and `args.len` how many there are.
- `on_output(function)` is handed each line a program prints, without its newline. Until it is called
  the lines go to standard output, or nowhere from a restricted interpreter.
- **Both are kept until the interpreter goes, with all they capture**, so neither may capture the
  interpreter: it would never go. Capture a `weak Slate`, and `get()` it inside.
- **Inside either, `call` works and `eval`, `pump` and `run_until_idle` are refused** with a `Failure`.
  Another interpreter may be made and used there. Dropping the last reference to the one that is
  running is safe: it goes when its run is over.
- **A panic is not caught.** It ends the process, as it does anywhere in sysl.

### Scripts you do not trust, and stopping one

```sysl
import dev.slatelang.slate.host.{Failure, restricted}

main()
    val s = restricted(16 * 1024 * 1024).unwrap()

    s.allow("slate:fs").unwrap()
    s.deny("slate:crypto").unwrap()
    s.seed(7)
    s.set_step_limit(100000)

    println(ended(s.eval("files.sl", "import { exists } from slate:fs")))
    println(ended(s.eval("keys.sl", "import { sha256 } from slate:crypto")))
    println(ended(s.eval("forever.sl", "while true\n    1")))
    println(ended(s.eval("after.sl", "1 + 1")))
end main

ended(r: Result[unit, Failure]) -> string = r match
    Ok(_) -> "ran"
    Err(why) -> why.outcome match
        StepLimit -> "took too many steps"
        Cancelled -> "was cancelled"
        OutOfMemory -> "ran out of memory"
        _ -> s"failed: ${why}"
```

prints `ran`, then the refusal of `slate:crypto`, then `took too many steps`, and `ran` again.

- `restricted(heap_bytes)` makes an interpreter whose scripts compute anything and touch nothing. What
  is off, what `allow` and `deny` change, and what this does and does not protect are as
  [Running a script you do not trust](#running-a-script-you-do-not-trust) says. The heap is 64 MiB
  where none is given.
- `set_step_limit(n)` bounds each later run, as [Stopping a run](#stopping-a-run) describes. **A
  restricted interpreter has no limit until you set one.**
- **Every function you define is a way out of the fence**, and its arguments are the script's to choose.
- **`canceller` is what another thread stops a run with**, and the only part of an interpreter another
  thread may hold. `cancel()` stops what is running, or the next run where nothing is. It is safe at
  any time: once the interpreter has gone it does nothing.

```sysl
import dev.slatelang.slate.host.restricted
import sh.sysl.libuv

main()
    val s = restricted().unwrap()
    val stop = s.canceller
    val watch = libuv.thread(() ->
        libuv.sleep(100)
        stop.cancel()).unwrap()

    s.eval("forever.sl", "while true\n    1") match
        Ok(_) -> println("ran")
        Err(why) -> println(s"${why}")

    watch.join().unwrap()
end main
```

This one's manifest depends on `github.com/sysl-lang/libuv` as well, which is where its thread comes
from. It prints `error: this program was cancelled by its host`, with the line the script had reached.

### Answering a script's imports

```sysl
import dev.slatelang.slate.host.restricted

main()
    val s = restricted().unwrap()

    s.on_output(line -> println(s"script: ${line}"))
    s.sources((from, wanted) ->
        if wanted == "./tools.sl" then Ok(("tools.sl", "export double(n) = n * 2")) else Err(s"${from} has nothing called ${wanted}")).unwrap()

    s.eval("main.sl", "import { double } from \"./tools.sl\"\nprint(double(21))").unwrap()

    s.eval("lost.sl", "import { x } from \"./lost.sl\"") match
        Ok(_) -> println("ran")
        Err(why) -> println(s"${why.file}:${why.line}: ${why.sentence}")
end main
```

prints

```text
script: 42
lost.sl:1: lost.sl has nothing called ./lost.sl
```

`sources(f)` lets a restricted interpreter's scripts import `.sl` modules that `f` supplies, and has to
come before the first run. `f` is given the name of the source the import is in and the path as it is
written, and answers the module's name and its source, or an `Err` whose sentence is what the import
fails with. [Supplying what a script imports](#supplying-what-a-script-imports) has the rules. `f` is
kept as a defined function is, so it captures a `weak Slate` where it needs the interpreter; `eval`,
`call`, `pump` and `run_until_idle` of the same interpreter fail inside it.

### An event loop of your own

`set_manual_loop(true)` makes `eval` and `call` return at the first thing they would wait for, and
leaves the waiting to you. `pump()` turns the loop once without waiting and answers whether anything is
still outstanding; `run_until_idle()` turns it until nothing is. `loop_fd()` is the descriptor to poll
and `loop_timeout()` how many milliseconds may pass before the next `pump`, as
[The event loop](#the-event-loop) describes. A `call` that has not finished answers its promise, as
`Other`.

`examples/package/` in the repository is a whole program built this way, and `scripts/package-check.sh`
builds and runs it.

## Limits

- **64 handles may be live in one process.** `slate_new` answers null past that; a freed handle's
  slot is taken again.
- **`heap_bytes` bounds what a program holds**, the contents of its strings, arrays and byte buffers
  included, and with them its timers, its generators and waiting calls, its compiled patterns, the
  modules its host supplied and the working memory of every `argon2` it is waiting for. A call that would build something past the limit
  — `"x".repeat(2000000000)`, a range read into an array, the keys of a large map, a small stream that
  unpacks into a large one — is refused before it is built. While one value is being made, its working
  storage may briefly stand beside it, so leave the process some room above the limit.
- **Running out of memory ends the program and cannot be caught by it.** The call answers `1` and
  `slate_error` says `this program has run out of memory`, at the line that asked. **Free the handle
  and make a new one**: every later call on that handle answers the same.
- **Nesting is bounded by the thread's stack, and going past it is a diagnostic.** Calls made from
  inside a builtin's callback, a `toString`, an operator method or a generator, source nested in
  brackets or blocks, and values nested in values are each refused with a line to look at, and the
  handle goes on working. An ordinary call that calls itself stops 10,000 deep.
- **A thread that calls slate needs 512 KiB of stack on macOS**, which is what a secondary thread is
  given there, **and 768 KiB on Linux**, where a thread has 8 MiB unless its maker asked for less.
  An embedded program may nest its source about 120 levels on macOS and 220 on Linux, however large
  the thread's stack is: a bracket is one level and a block or a lambda two, and each operator in one
  long `a + b + …` and each `elif` in one ladder is a level as well.
- **One call at a time on a handle.** Each call enters the handle's interpreter and leaves it, so two
  threads may each drive a handle of their own, but calls on ONE handle from several threads at once
  are not allowed — serialise them in C. `slate_cancel` is the exception.
- **Building the archive needs the compiler slate itself needs**: the `sysl` key in `sysl.hocon` names
  the oldest that will do.
