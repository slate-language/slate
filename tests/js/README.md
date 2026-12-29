# The differential corpus

Each `p*.sl` here is a program whose output is **the same from the interpreter and from the
JavaScript back end**, and that is the whole of what they are for:

    slate p1.sl                  > want.txt
    slate js p1.sl -o p1.js
    qjs p1.js                    > got.txt
    diff want.txt got.txt

**node runs them too, and that is the point of the exercise rather than a side effect** — the same
file, no flags, and a one-liner where the file is not wanted:

    slate js p1.sl | node -

`p7.sl` needs an event loop, so under quickjs it needs `qjs --std p7.js`: quickjs keeps its timers
on `os` rather than on the global and `--std` is what puts `os` there. node has all four timers as
globals and needs nothing. Every other program in this directory runs under a bare `qjs`.

**THEY ARE RUN BY `sysl test .` NOW, THROUGH NODE**, which is what `tests_js_run.sysl` does: the
interpreter side runs in the test process the way every other driver here does, the emitted program
is started as a subprocess, and the two outputs are diffed. `Runnable` in that file is the list, and
a walk beside it fails when a program is added here and not to the list.

`p9.sl` is the one left out: its exit status is half of what it is about and it calls `exit`, which
in the test process would take the suite with it. It is still run by hand, as below.

**That does not settle the `quickjs-ng` question, which is about a different thing.** Making the
emitted code run under an engine *linked into the compiler* would let a test assert on it without
starting a process, and would make `qjs` — an engine with no file system and no `os` on the global —
part of the routine check rather than an occasional one. It moves the compiler floor to 0.0.93 and
puts `--include-path quickjs=…` on every `sysl test .`, so it remains the user's call.

Each program covers, in order: `wide.sl` is the fixture for a driver
test and the numbered ones cover arithmetic and printing; patterns, `match`,
labelled loops, closures and `try`/`catch`; classes, generators, `with`, defaults and spread
arguments; the `...` literals; the annotations, which are checked while a program runs; defaults
inside a pattern; the event loop; the file system and the environment; and a script's own arguments
and exit status.

**`p10.sl` is about the BUILTINS rather than about a construct**, which makes it the odd one here.
Every other program reaches a few builtins on the way to demonstrating something else; that one is
for the cases where JavaScript has an answer of its own and it is the wrong answer — a miss that is
`-1` rather than `null`, a `Number()` that trims and reads `""` as zero. It exists because `indexOf`
answered `-1` here for as long as this back end had one, and the golden tests in `tests_js.sysl`,
which pin the emitted TEXT, could not have seen it: the runtime those texts call into is a `raw"""`
block no expectation ever quotes.

**`p11.sl` is about a `type` being a VALUE**, and it earns its place because the two back ends hold
one entirely differently: the interpreter keeps a slot with the resolved pattern and a pointer to the
scope the declaration ran in, and the emitted program keeps the same pattern data `is` is emitted
against, captured lexically. Nothing about those two arrangements makes them agree — what a
`mismatch` report says is the only thing that does, so the program prints one for every shape a
pattern can be.

**`p12.sl` is about a rest parameter and an operator a class answers for.** The two back ends hold
both entirely differently — the interpreter gathers the surplus into an array before it binds
anything and looks a hook up through `field_from`, and the emitted program uses JavaScript's own
`...` and `SObj.lookup` — so what they print is the only thing that says they agree. It carries the
refusals too, an operator with no hook still having to name itself.

**`p29.sl` is about what `files(root)` REFUSES, and it writes its request lines onto a socket for a
reason.** A traversal is a question about the path a client wrote, and no URL parser will carry one:
`fetch` resolves `..` and reads `%2e%2e` as a dotted segment before a byte leaves the process, which
is why `curl` needs `--path-as-is` to ask the same question. So the program is `p26.sl`'s
arrangement — a server and a client in one program — with the request written as text. Every answer
says whether the file it planted *above* the root came back, so a refusal is checked against what it
was refusing rather than only against its own status line.

**`p33.sl` is about a PROPERTY, and the astral string is why it is a corpus file rather than only a
unit test.** `.length` on a string, an array and the bytes under text is one table in each back end —
`method.sysl`'s `properties_of` and `js_rt_method.sysl`'s `PROPERTIES` — and the emitted form could
have been the host's own `.length`, which counts UTF-16 units where slate counts characters. Every
ASCII string in every other program agrees either way, so `"a👋"` is the whole of the check. The
refusals travel with it: a read-only property, and a property called as though it were a method, each
having to say so in the same words on both hosts.

**`p36.sl` is about `Set` and `Map`, and the CONSEQUENCES of each being one design twice.** The
interpreter keeps each in the very table an object is and the JavaScript runtime keeps each in `SObj`,
which is that table again — so a number and a real that are equal share a key, two arrays written alike
share one, a class with a `hash` decides its own members, and the walk gives back the order things went
in. Reaching for the host's own `Map` and `Set` is the version that would have failed here: they key on
SameValueZero, so `1` and `1.0` would be two entries and a class's hooks would never be asked. The
renderings are the other half — `print` and `toJSON` write a set as an array and a map as an array of
pairs on both hosts, where a JavaScript host says `Set(2) {1, 2}` and `{}`. And `size` is a property on
both, with `.length` a missing name on both.

**`p37.sl` is about a file's body being an async context, and the two back ends reach that by
different routes.** The interpreter compiles the file's chunk with the flag an `async` definition's
body carries and starts it as a coroutine, turning the loop until its promise settles; `slate js`
emits the file into an `async` function and writes `await` where the program did. So what the file
asserts is the ORDERING, which is the half that could disagree: a statement between two `await`s
happening between them, a timer armed below an `await` being armed in the resumption rather than
before it, and a `for await` walking its source once over both an asynchronous source and a
generator.

**`p38.sl` is about actors, and it is here rather than only in `tests/lang/` because a node worker is
the bundle read back from the FILE it was written to.** `slate test --js` compiles a whole directory
into one program and hands it to node; this path writes one program to a file and runs it, which is
the path `new Worker(__filename)` actually takes. What it asserts is what a program can see about an
actor on both back ends: state kept and answered about, a class instance and a data variant crossing
as themselves, bytes copied and `transfer` emptying the sender's buffer, a cycle arriving as a cycle,
an actor that faults rejecting both its `ask` and its `done` with the same sentence, and `stop`
settling `done` with `null`. **Nothing in it prints a handle** — an actor's number is the
interpreter's slot on one side and a worker's id on the other.

**`p63.sl` is about what an actor PRINTS**: as it is made, from a module it loads, before an answer and
before a fault, from an actor of an actor, more of it than may be unsaid at once, and from a timer left
running after `stop`. Every order in it is fixed by an answer.

**`p39.sl` is about how a real is written, and the two halves of that share no code.** Under `slate
js` the host's own `String(x)` is the answer; in the interpreter `real_text` searches `%g` from one
significant figure to seventeen for the first that reads back, and then lays the digits out by
JavaScript's rule rather than C's. So the file is heavy on exactly the values where a fixed number of
figures and the shortest one part company — `0.1 + 0.2`, a seventeen-figure double, the ends of the
plain band at `1e21` and `1e-7` — and it pins the whole-number cases beside them, those being the
ones both rules already agreed about.

**`dom/` is a run of its own and needs jsdom** — see `dom/README.md`.

**`p8.sl` writes into `tests/js/scratch/` and takes it away again**, so that running it twice says
the same thing and running it leaves nothing behind — the directory is git-ignored for the run that
does not reach the end. It needs node: a file system is the one thing quickjs has none of that node
brings, and under `qjs` every call in it answers *"`existsSync` needs a file system, and this
JavaScript host has none"*.

**`p9.sl` is the one whose EXIT STATUS is part of the comparison, and it is the only one.** It is
slate as a scripting language — a `#!` line the lexer skips, `args`, and `exit(3)` — so a diff of the
output alone would miss half of what it is about:

    slate p9.sl one two three                    > want.txt ; echo $?
    slate js p9.sl -o p9.js && node p9.js one two three > got.txt ; echo $?

Both print eight identical lines and both leave with **3**; `qjs --std p9.js one two three` agrees
with them, taking its arguments off `scriptArgs` rather than off `process.argv`. It is also the one
program here that begins with a shebang, which is the point: the same bytes are a file the kernel can
start and a file both back ends read.

**`p7.sl` runs its phases one after another, and that is the test's own correctness rather than
slate's.** Two timers due at the same instant fire in an order neither loop promises, and a repeating
timer drifts by however long its callback took — an earlier draft asked both questions and the two
loops disagreed about both, which says nothing about either.

`mods/` holds the programs of **more than one file**, which are the same corpus with the same
command — `slate js mods/two.sl -o two.js` writes every module of the program into one file, so
nothing about running them differs.

- `lib.sl` is what the other three import: a value, a function, a type and one name it does not
  export.
- `two.sl` imports names from it, one of them under another name, and one of them a type.
- `star.sl` imports the module itself.
- `blames.sl` is the one worth keeping in mind, because it is why a marker in a program of several
  files carries the file as well as the line: it catches a fault raised in `faulty.sl` and prints
  the file and line the fault says it came from, then does the same for a fault of its own. Both
  answers have to be the file the code was written in rather than the file that called it.

**A fault that is not caught is the one thing these cannot compare**, which is why `p5.sl` catches
the ones it is about: the interpreter draws a caret diagram against the source and a JavaScript
engine throws, so the two disagree about the presentation of every fault while agreeing about its
sentence. What a program here compares is what a program *prints*.

`tests/mods/` is the interpreter's own module corpus and every program in it that runs without the
event loop agrees too, which is worth running after a change to the emitter — `main.sl`, `star.sl`,
`diamond.sl`, `uses_deep.sl`, `uses_types.sl`, `uses_menagerie.sl`, `uses_twice_exported.sl`,
`uses_reexport.sl`, `uses_counter.sl`, `uses_snapshot.sl` and `examples/modules.sl`.
