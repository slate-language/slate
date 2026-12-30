// `watch` and `unwatch` in `slate:fs`: being told what changed under a directory.
//
// **Every wait here is a wait FOR an event, with a limit, and never a fixed sleep.** A watcher's
// events arrive whenever the operating system gets round to them, and a loaded machine is slower
// than an idle one by more than any fixed pause would allow for. So each test polls what its
// watcher has heard until the event it wants is there or `Patience` runs out -- which costs nothing
// when the event is prompt and fails rather than hangs when it never comes.
//
// **A watcher is proved to be listening before anything is changed.** FSEvents starts its stream a
// moment after it is asked to, and a change made in that moment is not reported to anybody. So
// `listening` writes probe files until one of them is heard, and only then does a test make the
// change it is about. Every assertion names its own file, so a late probe event cannot be mistaken
// for the one a test wanted.

import { watch, unwatch, mkdirSync, writeFileSync, appendFileSync, removeSync, renameSync, rmdirSync, readDirSync, statSync } from slate:fs
import { pid, run } from slate:process

// How long a test waits for an event before it says it never came, in milliseconds.
//
// **Counted in turns of a ten-millisecond sleep**, so a machine too busy to give this program a turn does
// not run the limit out while it stands still.
val Patience = 15000

// A value whose type the checker cannot see, so that a refusal is the MACHINE's rather than the
// pass's. `tests/lang/spawn.sl` has the same helper for the same reason.
anything(v) = v

var made = 0

// A directory of this test's own. **Named for the process**, because the interpreter's run and
// node's run of this file are two processes that may be running at the same moment.
scratch(name)
    made = made + 1

    val dir = "/tmp/slate-watch-" + string(pid()) + "-" + string(made) + "-" + name

    mkdirSync(dir)
    dir

// Give a scratch directory back, with everything in it.
scrub(dir)
    for name in readDirSync(dir).value
        val inside = dir + "/" + name

        if statSync(inside).value.isDir
            scrub(inside)
        else
            removeSync(inside)

    rmdirSync(dir)

// Whether a probe has been heard.
probed(heard) = heard.some(e -> e.path != null && e.path.contains(".probe"))

// Watch `dir`, keeping everything it reports, and come back once the watcher has been heard from.
async listening(dir)
    val heard = []
    val started = watch(dir, e -> heard.push(e))

    assert(started.ok, "the watch did not start: " + string(started.error ?? ""))

    var n = 0

    while !probed(heard)
        if n * 20 > Patience
            unwatch(started.value)
            assert(false, "the watcher never heard its own probes")

        n = n + 1
        writeFileSync(dir + "/.probe" + string(n), "x")
        await sleep(20)

    { id: started.value, heard: heard }

// Wait until the watcher has heard something `wanted` accepts, and say whether it did.
async heardOf(w, wanted)
    var waited = 0

    while !w.heard.some(wanted)
        if waited > Patience then return false

        await sleep(10)
        waited = waited + 10

    true

// -- what each change is heard as -----------------------------------------------------------------

@test
async A_NEW_FILE_IS_HEARD_AS_A_RENAME_NAMING_IT()
    val dir = scratch("create")
    val w = await listening(dir)

    writeFileSync(dir + "/fresh.txt", "one")

    val came = await heardOf(w, e -> e.path == "fresh.txt")

    unwatch(w.id)

    assert(came, "nothing was heard about fresh.txt")

    // **The event is the two fields and nothing else**: the path relative to the directory, and
    // node's word for a name appearing.
    assertEq(w.heard.find(e -> e.path == "fresh.txt"), { path: "fresh.txt", kind: "rename" })
    scrub(dir)

@test
async A_FILE_WRITTEN_TO_IS_HEARD_AND_ITS_KIND_IS_ONE_OF_THE_TWO_WORDS()
    val dir = scratch("modify")

    writeFileSync(dir + "/kept.txt", "one")

    val w = await listening(dir)

    appendFileSync(dir + "/kept.txt", " two")

    val came = await heardOf(w, e -> e.path == "kept.txt")

    unwatch(w.id)

    assert(came, "nothing was heard about kept.txt")

    // **Not pinned to `change`, and that is FSEvents and not slate.** It carries a file's recent
    // history in the flags of a later event, so a file made a moment ago is still reported as a
    // rename when it is written to. What a program may count on is that it is told.
    for e in w.heard.filter(e -> e.path == "kept.txt")
        assert(e.kind == "change" || e.kind == "rename", "an event's kind is change or rename")

    scrub(dir)

@test
async A_REMOVED_FILE_IS_HEARD_AS_A_RENAME()
    val dir = scratch("remove")

    writeFileSync(dir + "/doomed.txt", "one")

    val w = await listening(dir)

    removeSync(dir + "/doomed.txt")

    val came = await heardOf(w, e -> e.path == "doomed.txt" && e.kind == "rename")

    unwatch(w.id)

    assert(came, "the removal was not heard as a rename")
    scrub(dir)

@test
async A_RENAME_IS_HEARD_FOR_THE_OLD_NAME_AND_THE_NEW_ONE()
    val dir = scratch("rename")

    writeFileSync(dir + "/before.txt", "one")

    val w = await listening(dir)

    renameSync(dir + "/before.txt", dir + "/after.txt")

    val old = await heardOf(w, e -> e.path == "before.txt" && e.kind == "rename")
    val fresh = await heardOf(w, e -> e.path == "after.txt" && e.kind == "rename")

    unwatch(w.id)

    assert(old, "the old name was not heard")
    assert(fresh, "the new name was not heard")
    scrub(dir)

// -- the whole tree -------------------------------------------------------------------------------

@test
async A_CHANGE_IN_A_SUBDIRECTORY_IS_HEARD_WITH_ITS_PATH_FROM_THE_TOP()
    val dir = scratch("deep")

    mkdirSync(dir + "/sub")

    val w = await listening(dir)

    writeFileSync(dir + "/sub/inner.txt", "one")

    val came = await heardOf(w, e -> e.path == "sub/inner.txt")

    unwatch(w.id)

    assert(came, "nothing was heard about sub/inner.txt")
    scrub(dir)

@test
async A_DIRECTORY_MADE_AFTER_THE_WATCH_BEGAN_IS_WATCHED_TOO()
    // **The tree is the tree as it is NOW**, not as it was when the watch began: a development
    // server whose project grows a directory has to hear what is written into it.
    val dir = scratch("grown")
    val w = await listening(dir)

    mkdirSync(dir + "/later")
    writeFileSync(dir + "/later/new.txt", "one")

    val came = await heardOf(w, e -> e.path == "later/new.txt")

    unwatch(w.id)

    assert(came, "nothing was heard about later/new.txt")
    scrub(dir)

@test
async A_CHANGE_AND_A_REMOVAL_AND_A_RENAME_IN_A_DIRECTORY_MADE_LATER_ARE_HEARD()
    val dir = scratch("later")
    val w = await listening(dir)

    mkdirSync(dir + "/later")
    writeFileSync(dir + "/later/kept.txt", "one")
    writeFileSync(dir + "/later/doomed.txt", "one")
    writeFileSync(dir + "/later/before.txt", "one")

    val made = await heardOf(w, e -> e.path == "later/before.txt")

    // **From here on**: what was heard of the files being made is not what this test is about.
    w.heard.clear()
    appendFileSync(dir + "/later/kept.txt", " two")
    removeSync(dir + "/later/doomed.txt")
    renameSync(dir + "/later/before.txt", dir + "/later/after.txt")

    val changed = await heardOf(w, e -> e.path == "later/kept.txt")
    val gone = await heardOf(w, e -> e.path == "later/doomed.txt" && e.kind == "rename")
    val old = await heardOf(w, e -> e.path == "later/before.txt" && e.kind == "rename")
    val fresh = await heardOf(w, e -> e.path == "later/after.txt" && e.kind == "rename")

    unwatch(w.id)

    assert(made, "nothing was heard about later/before.txt")
    assert(changed, "the change was not heard")
    assert(gone, "the removal was not heard")
    assert(old, "the old name was not heard")
    assert(fresh, "the new name was not heard")
    scrub(dir)

@test
async A_DIRECTORY_MADE_AND_FILLED_AT_ONCE_IS_HEARD_WHOLE()
    // **There is no turn of the loop between any two of these**, so every one of them is on the disk
    // before anything can be told that the first directory is there.
    val dir = scratch("filled")
    val w = await listening(dir)

    mkdirSync(dir + "/a")
    mkdirSync(dir + "/a/b")
    mkdirSync(dir + "/a/b/c")
    writeFileSync(dir + "/a/one.txt", "1")
    writeFileSync(dir + "/a/b/two.txt", "2")
    writeFileSync(dir + "/a/b/c/three.txt", "3")

    val one = await heardOf(w, e -> e.path == "a/one.txt")
    val two = await heardOf(w, e -> e.path == "a/b/two.txt")
    val three = await heardOf(w, e -> e.path == "a/b/c/three.txt")

    // And the innermost is watched, and not only read once.
    writeFileSync(dir + "/a/b/c/four.txt", "4")

    val four = await heardOf(w, e -> e.path == "a/b/c/four.txt")

    unwatch(w.id)

    assert(one, "nothing was heard about a/one.txt")
    assert(two, "nothing was heard about a/b/two.txt")
    assert(three, "nothing was heard about a/b/c/three.txt")
    assert(four, "nothing was heard about a/b/c/four.txt")
    scrub(dir)

@test
async A_DIRECTORY_REMOVED_IS_HEARD_WITH_WHAT_WAS_IN_IT()
    val dir = scratch("undone")

    mkdirSync(dir + "/sub")
    writeFileSync(dir + "/sub/inner.txt", "one")

    val w = await listening(dir)

    removeSync(dir + "/sub/inner.txt")
    rmdirSync(dir + "/sub")

    val inner = await heardOf(w, e -> e.path == "sub/inner.txt" && e.kind == "rename")
    val sub = await heardOf(w, e -> e.path == "sub" && e.kind == "rename")

    // **The name is free again, and a directory made under it is watched like the first.**
    mkdirSync(dir + "/sub")
    writeFileSync(dir + "/sub/second.txt", "one")

    val second = await heardOf(w, e -> e.path == "sub/second.txt")

    unwatch(w.id)

    assert(inner, "the file's removal was not heard")
    assert(sub, "the directory's removal was not heard")
    assert(second, "the directory made again was not watched")
    scrub(dir)

@test
async THE_WATCHED_DIRECTORY_ITSELF_REMOVED_IS_HEARD_UNDER_ITS_OWN_NAME()
    val dir = scratch("whole")

    writeFileSync(dir + "/inside.txt", "one")

    val w = await listening(dir)

    scrub(dir)

    // **Only the directory itself is asked about**: whether each thing in it is reported as well is the
    // platform's, FSEvents saying nothing of them once the directory they were in has gone.
    val itself = await heardOf(w, e -> e.path != null && dir.endsWith("/" + e.path) && e.kind == "rename")

    // Where that ended the watch the id names nothing by now, which is not an error either.
    unwatch(w.id)

    assert(itself, "the directory was not heard")

@test
async THREE_HUNDRED_FILES_AT_ONCE_ARE_EACH_HEARD()
    val dir = scratch("many")
    val w = await listening(dir)

    mkdirSync(dir + "/many")

    for i in 0..<300
        writeFileSync(dir + "/many/" + string(i) + ".txt", "x")

    val names = Set()
    var waited = 0

    while names.size < 300 && waited <= Patience
        for e in w.heard
            if e.path != null && e.path.startsWith("many/") then names.add(e.path)

        w.heard.clear()
        await sleep(10)
        waited = waited + 10

    unwatch(w.id)
    assertEq(names.size, 300)
    scrub(dir)

// -- a directory that may not be read ---------------------------------------------------------------

// Whether each directory takes a watcher of its own here, which is what has one that may not be read to
// tell of. FSEvents on macOS watches the tree whole.
async watchesEachDirectory() = (await run("uname", [])).value.out.trim() != "Darwin"

@test
async A_DIRECTORY_THAT_MAY_NOT_BE_READ_DOES_NOT_STOP_THE_REST_BEING_WATCHED()
    val dir = scratch("locked")

    mkdirSync(dir + "/locked")
    await run("chmod", ["0", dir + "/locked"])

    // **An administrator may read anything**, so there is nothing to refuse one.
    if readDirSync(dir + "/locked").ok
        scrub(dir)
        skip("an administrator may read every directory")

    val w = await listening(dir)

    writeFileSync(dir + "/beside.txt", "one")

    val came = await heardOf(w, e -> e.path == "beside.txt")

    unwatch(w.id)
    await run("chmod", ["700", dir + "/locked"])
    scrub(dir)

    assert(came, "nothing was heard about beside.txt")

    val told = w.heard.filter(e -> e.kind == "error")

    if await watchesEachDirectory()
        assertEq(told, [{ path: null, kind: "error",
            error: "some of " + dir + " is not being watched, and changes there will not be heard: locked may not be read -- give this user permission to read it, and it will be watched" }])
    else
        assertEq(told, [])

@test
async A_DIRECTORY_THAT_MAY_NOT_ITSELF_BE_READ_IS_AN_ERROR_RESULT_WHERE_IT_IS_WATCHED_BY_ITSELF()
    if !await watchesEachDirectory() then skip("FSEvents watches a directory this program may not read")

    val dir = scratch("refused")

    await run("chmod", ["0", dir])

    if readDirSync(dir).ok
        scrub(dir)
        skip("an administrator may read every directory")

    val r = watch(dir, e -> e)

    await run("chmod", ["700", dir])
    scrub(dir)
    assertEq(r, { ok: false, error: "cannot watch " + dir + ": it may not be read -- give this user permission to read it, then start the program again" })

// -- stopping -------------------------------------------------------------------------------------

@test
async A_STOPPED_WATCHER_HEARS_NOTHING_MORE()
    // **An absence needs a witness**, so a second watcher on the same directory stays running: once
    // it has heard the change, the stopped one has had every chance to hear it too.
    val dir = scratch("stop")
    val stopped = await listening(dir)
    val witness = await listening(dir)

    unwatch(stopped.id)
    writeFileSync(dir + "/after.txt", "one")

    val came = await heardOf(witness, e -> e.path == "after.txt")

    unwatch(witness.id)

    assert(came, "the witness heard nothing")
    assertEq(stopped.heard.some(e -> e.path == "after.txt"), false)
    scrub(dir)

@test
async A_WATCHER_STOPPED_WHILE_CHANGES_ARE_ARRIVING_HEARS_NONE_OF_THE_REST()
    val dir = scratch("midway")
    val witness = await listening(dir)
    val heard = []
    var id = null

    // **It stops itself from inside the first event of the burst**, with the rest already queued.
    val started = watch(dir, e ->
        if e.path != null && e.path.startsWith("burst")
            heard.push(e)
            unwatch(id))

    id = started.value

    var n = 0

    // A watcher takes a moment to start, so the burst goes on until its first event has been heard.
    while heard.length == 0 && n * 20 <= Patience
        for i in 0..<20
            n = n + 1
            writeFileSync(dir + "/burst" + string(n), "x")

        await sleep(20)

    writeFileSync(dir + "/last.txt", "x")

    val came = await heardOf(witness, e -> e.path == "last.txt")

    unwatch(witness.id)
    unwatch(id)

    assert(came, "the witness heard nothing")
    assertEq(heard.length, 1)
    scrub(dir)

@test
async STOPPING_A_WATCHER_TWICE_OR_ONE_THAT_IS_NOT_THERE_IS_NOT_AN_ERROR()
    val dir = scratch("twice")
    val w = await listening(dir)

    assertEq(unwatch(w.id), null)
    assertEq(unwatch(w.id), null)
    assertEq(unwatch(987654321), null)
    scrub(dir)

@test
async unwatch_GIVEN_A_TIMER_S_ID_LEAVES_THE_TIMER_ALONE()
    // Ids come from one counter in the interpreter, so this is what says `unwatch` stops only a
    // watcher and never whatever else an id happens to name.
    var fired = false

    ring()
        fired = true

    val t = setTimeout(ring, 20)

    unwatch(t)
    await sleep(60)
    assert(fired)

// -- keeping the program alive --------------------------------------------------------------------

@test
async A_WATCHER_KEEPS_THE_PROGRAM_RUNNING_UNTIL_IT_IS_STOPPED()
    // **Nothing but the watcher can wake this await**: `listening`'s timers have all run by the
    // time it answers, the write is a blocking one, and there is no timer here at all. A watcher
    // that did not keep the program alive would leave the loop empty with the promise unsettled,
    // which both back ends report as a failure -- and one that never let go would leave this test's
    // handle open, which the interpreter names.
    val dir = scratch("alive")
    val heardFinal = pending()
    var settled = false
    val heard = []
    val started = watch(dir, e ->
        heard.push(e)

        if e.path == "final.txt" && !settled
            settled = true
            settle(heardFinal, true))

    assert(started.ok, "the watch did not start: " + string(started.error ?? ""))

    var n = 0

    while !probed(heard) && n * 20 <= Patience
        n = n + 1
        writeFileSync(dir + "/.probe" + string(n), "x")
        await sleep(20)

    writeFileSync(dir + "/final.txt", "x")

    assertEq(await heardFinal, true)
    unwatch(started.value)
    scrub(dir)

// -- what is refused, and how ---------------------------------------------------------------------

@test
A_DIRECTORY_THAT_IS_NOT_THERE_IS_AN_ERROR_RESULT()
    val r = watch("/tmp/slate-watch-nowhere-" + string(pid()), e -> e)

    assertEq(r.ok, false)
    assert(r.error.contains("cannot watch /tmp/slate-watch-nowhere-"), r.error)
    assert(r.error.contains("ENOENT"), r.error)

@test
A_FILE_IS_NOT_A_DIRECTORY_TO_WATCH()
    val dir = scratch("file")

    writeFileSync(dir + "/plain.txt", "one")

    val r = watch(dir + "/plain.txt", e -> e)

    assertEq(r.ok, false)
    assert(r.error.contains("it is not a directory"), r.error)
    scrub(dir)

@test
A_CALL_WRITTEN_WRONG_IS_A_FAULT_AND_NOT_A_RESULT()
    // **A wrong argument is a defect in the program**, which is `slate:fs`'s rule: `readFile(42)`
    // faults where `readFile("/gone")` answers.
    assertFaults(() -> watch(anything(42), e -> e), "`watch` takes a directory, and this is")
    assertFaults(() -> watch("/tmp", anything(3)), "`watch` needs a function to call")
    assertFaults(() -> anything(watch)("/tmp"), "`watch` takes a directory and a function, and was given 1 argument")
    assertFaults(() -> unwatch(anything("x")), "a watcher is stopped by the id `watch` answered")
