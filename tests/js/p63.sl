// What an actor prints, on both back ends.
//
// **Every order here is fixed by an answer**: a line is out before the answer its actor sent after it,
// and nothing is promised between an actor's line and one the program prints without waiting. Under
// `slate js` that includes what an actor prints as it is made, `spawn` answering there before its worker
// has begun -- so each actor is asked something before the program prints again.

import { spawn, send, ask, stop, done } from slate:actor
import { word } from "./mods/speaks.sl"

actor Inner
    var made = print("inner is made")

    on count(self, n)
        for i in 0..<n
            print("inner", word(i))

        return n

actor Outer
    var name
    var kid = spawn(Inner)

    async on go(self, n)
        // The inner one has been made, and has printed so, once it answers.
        await ask(self.kid.count, 0)
        print(self.name, "asks")

        val got = await ask(self.kid.count, n)

        print(self.name, "was told", got)
        return got

    on broken(self)
        print(self.name, "is about to break")
        assert(false, "it broke")

    on later(self) = setTimeout(() -> print(self.name, "late"), 30)

print("main")

val a = spawn(Outer, "outer")

// The module its worker loads prints, and so does the one its own actor loads.
print("answered", await ask(a.go, 3))
print("answered", await ask(a.go, 0))

try
    await ask(a.broken)
catch e
    print("caught", e.message)

// An empty line, one of characters two bytes and four bytes long, and several values.
actor Odd
    on say(self)
        print("")
        print("日本語 👋", [1, "two"], { three: 3 }, null)
        print("two\nlines")

        return "said"

val odd = spawn(Odd)

print(await ask(odd.say))

// More than an actor may have unsaid at once, counted by an answer.
actor Flood
    on pour(self, n)
        for i in 0..<n
            print(s"${i} ${"-".repeat(200)}")

        return n

val flood = spawn(Flood)

print("poured", await ask(flood.pour, 12000))
stop(flood)
await done(flood)
print("the flood is over")

// The program's last lines are said, and this comes out after them: the timer is what the actor waits
// for once it has been asked to stop.
val z = spawn(Outer, "last")

await ask(z.go, 0)
send(z.later)
stop(z)
print("end of main")
