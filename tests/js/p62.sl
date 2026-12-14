// `slice` on a string, on both back ends: an array's rule, counted in characters.
//
// **Every answer is printed beside `s[a..<b]` written out with the same positions**, so a back end
// that counted UTF-16 units, or bytes, or clamped differently, says so twice. The strings carry an
// astral character (an emoji, two UTF-16 units), CJK (three UTF-8 bytes each) and a combining mark
// (a character of its own, which `e\u{301}` is two of).

val words = ["", "abc", "日本語", "a👋b", "e\u{301}x", "👋👋👋", "a👋日e\u{301}z"]
val ends = [-9, -3, -2, -1, 0, 1, 2, 3, 4, 9]

// Where `slice` reads a position, as `s[a..<b]` has to be told it: folded from the end, then clamped.
position(i, n) =
    val k = if i < 0 then n + i else i

    if k < 0 then 0 else if k > n then n else k

for s in words
    val n = s.length

    for a in ends
        val lo = position(a, n)
        val tail = s.slice(a)

        print(s"[${tail}] ${tail == s[lo..<n]} ${tail.length}")

        for b in ends
            val hi = position(b, n)
            val got = s.slice(a, b)
            val want = if hi > lo then s[lo..<hi] else ""

            print(s"${a} ${b} [${got}] ${got == want} ${got.length} ${slice(s, a, b) == got}")

print("日本語".slice(1), "hello".slice(-3, -1), slice("a👋b", 1, 2), "abc".slice(2, 1) == "")
