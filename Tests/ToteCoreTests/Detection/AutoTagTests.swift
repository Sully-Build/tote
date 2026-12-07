import Testing

@testable import ToteCore

/// Auto-tags error, stack trace and terminal output (DESIGN.md section 0,
/// item 4) over real-world samples. Every sample is plain text, so its kind
/// is `.text`: a trace or a shell session is not source code.
struct AutoTagTests {
  struct Row: CustomTestStringConvertible, Sendable {
    let label: String
    let text: String
    let tags: Set<AutoTag>
    var testDescription: String { label }
  }

  static let samples: [Row] = [
    Row(
      label: "Node.js uncaught TypeError",
      text: """
        /Users/me/app/index.js:3
          foo.bar();
              ^

        TypeError: Cannot read properties of undefined (reading 'bar')
            at Object.<anonymous> (/Users/me/app/index.js:3:7)
            at Module._compile (node:internal/modules/cjs/loader:1554:14)
            at Object..js (node:internal/modules/cjs/loader:1706:10)
            at Module.load (node:internal/modules/cjs/loader:1289:32)
            at node:internal/main/run_main_module:36:49

        Node.js v22.14.0
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Node.js error with a code",
      text: """
        Error [ERR_MODULE_NOT_FOUND]: Cannot find package 'zod' imported from /app/src/index.ts
            at packageResolve (node:internal/modules/esm/resolve:873:9)
            at moduleResolve (node:internal/modules/esm/resolve:946:18)
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Chrome console",
      text: """
        Uncaught TypeError: Cannot read properties of null (reading 'addEventListener')
            at main.js:12:9
            at HTMLDocument.<anonymous> (main.js:20:3)
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Firefox / Safari console",
      text: """
        TypeError: el is null
        init@http://localhost:8080/main.js:12:9
        @http://localhost:8080/main.js:20:3
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Python traceback",
      text: """
        Traceback (most recent call last):
          File "/Users/me/app/main.py", line 10, in <module>
            main()
          File "/Users/me/app/main.py", line 7, in main
            return int(value)
                   ^^^^^^^^^^
        ValueError: invalid literal for int() with base 10: 'abc'
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Python traceback, one frame",
      text: """
        Traceback (most recent call last):
          File "<stdin>", line 1, in <module>
        KeyError: 'name'
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Swift runtime trap with stack trace",
      text: """
        Swift/ContiguousArrayBuffer.swift:690: Fatal error: Index out of range
        Current stack trace:
        0    libswiftCore.dylib                 0x000000019d4a8f6c _assertionFailure(_:_:file:line:flags:) + 176
        1    libswiftCore.dylib                 0x000000019d50c6f8 _ArrayBuffer._checkInoutAndNativeTypeCheckedBounds(_:wasNativeTypeChecked:) + 0
        2    demo                               0x0000000102a03e4c main + 140
        3    dyld                               0x000000019926e0e0 start + 2360
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Swift backtracer (Swift 5.9+)",
      text: """
        💣 Program crashed: System trap at 0x0000000100003f2c

        Thread 0 crashed:

        0 0x0000000100003f2c main + 44 in demo at /tmp/demo.swift:3:5
        1 0x000000019926e0e0 start + 2360 in dyld
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "macOS crash report thread",
      text: """
        Thread 0 Crashed::  Dispatch queue: com.apple.main-thread
        0   libswiftCore.dylib            \t       0x19d4a8f6c _assertionFailure(_:_:file:line:flags:) + 176
        1   Demo                          \t       0x102a03e4c ContentView.body.getter + 140 (ContentView.swift:12)
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "lldb backtrace",
      text: """
        * thread #1, queue = 'com.apple.main-thread', stop reason = EXC_BAD_ACCESS (code=1, address=0x0)
          * frame #0: 0x0000000100003f2c demo`main at main.swift:3:5
            frame #1: 0x000000019926e0e0 dyld`start + 2360
        """,
      tags: [.stackTrace]),
    Row(
      label: "Go panic",
      text: """
        panic: runtime error: index out of range [5] with length 3

        goroutine 1 [running]:
        main.main()
        \t/Users/me/go/src/demo/main.go:8 +0x1d
        exit status 2
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Java exception",
      text: """
        Exception in thread "main" java.lang.NullPointerException: Cannot invoke "String.length()" because "s" is null
        \tat com.example.App.length(App.java:12)
        \tat com.example.App.main(App.java:5)
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "C# unhandled exception",
      text: """
        Unhandled exception. System.InvalidOperationException: Sequence contains no elements
           at System.Linq.ThrowHelper.ThrowNoElementsException()
           at Program.Main(String[] args) in /src/Program.cs:line 5
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Rust panic with backtrace",
      text: """
        thread 'main' panicked at src/main.rs:4:5:
        index out of bounds: the len is 3 but the index is 10
        stack backtrace:
           0: rust_begin_unwind
                     at /rustc/90b35a6239c3d8bdabc530a6a0816f7ff89a0aaf/library/std/src/panicking.rs:665:5
           1: core::panicking::panic_fmt
                     at /rustc/90b35a6239c3d8bdabc530a6a0816f7ff89a0aaf/library/core/src/panicking.rs:74:14
           2: demo::main
                     at ./src/main.rs:4:5
        note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "Ruby",
      text: """
        /Users/me/app.rb:3:in 'Integer#/': divided by 0 (ZeroDivisionError)
        \tfrom /Users/me/app.rb:3:in 'Object#divide'
        \tfrom /Users/me/app.rb:6:in '<main>'
        """,
      tags: [.error, .stackTrace]),
    Row(
      label: "PHP",
      text: """
        PHP Fatal error:  Uncaught Exception: boom in /var/www/index.php:3
        Stack trace:
        #0 /var/www/index.php(7): fail()
        #1 {main}
          thrown in /var/www/index.php on line 3
        """,
      tags: [.error, .stackTrace]),

    // Errors without a stack trace.
    Row(
      label: "Swift compiler error",
      text: """
        /Users/me/tote/Sources/ToteCore/A.swift:12:5: error: cannot find 'x' in scope
           10 |   func f() {
           11 |     let y = 1
           12 |     x = y
              |     `- error: cannot find 'x' in scope
        """,
      tags: [.error]),
    Row(
      label: "TypeScript compiler error",
      text: "src/index.ts(3,7): error TS2322: Type 'string' is not assignable to type 'number'.",
      tags: [.error]),
    Row(
      label: "Rust compiler error",
      text: """
        error[E0425]: cannot find value `x` in this scope
         --> src/main.rs:2:13
        """,
      tags: [.error]),
    Row(
      label: "Python one-line error",
      text: "ModuleNotFoundError: No module named 'requests'",
      tags: [.error]),
    Row(
      label: "log line with level",
      text: "2026-12-07T10:00:00Z ERROR [api] request failed: upstream timed out",
      tags: [.error]),
    Row(
      label: "logfmt level",
      text: #"time=2026-12-07T10:00:00Z level=error msg="db down" attempt=3"#,
      tags: [.error]),

    // Terminal output.
    Row(
      label: "git status in zsh",
      text: """
        me@MacBook-Pro tote % git status
        On branch main
        Your branch is up to date with 'origin/main'.

        nothing to commit, working tree clean
        """,
      tags: [.terminalOutput]),
    Row(
      label: "bash prompt with ls -l",
      text: """
        me@box:~/tote$ ls -l
        total 16
        -rw-r--r--  1 me  staff  1071 Dec  7 00:10 LICENSE
        drwxr-xr-x  5 me  staff   160 Dec  7 00:10 Sources
        """,
      tags: [.terminalOutput]),
    Row(
      label: "dollar prompt and npm output",
      text: """
        $ npm install
        added 212 packages, and audited 213 packages in 3s
        found 0 vulnerabilities
        """,
      tags: [.terminalOutput]),
    Row(
      label: "npm error output, no prompt",
      text: """
        npm error code ENOENT
        npm error syscall open
        npm error path /Users/me/app/package.json
        """,
      tags: [.error, .terminalOutput]),
    Row(
      label: "git push output, no prompt",
      text: """
        Enumerating objects: 5, done.
        Counting objects: 100% (5/5), done.
        To github.com:Sully-Build/tote.git
           3bc36f7..38d2b1d  slice/S5 -> slice/S5
        """,
      tags: [.terminalOutput]),
    Row(
      label: "swift build progress",
      text: """
        [1/4] Compiling ToteCore Detection.swift
        [2/4] Emitting module ToteCore
        Build complete! (3.21s)
        """,
      tags: [.terminalOutput]),
    Row(
      label: "zsh command not found",
      text: "zsh: command not found: pyhton",
      tags: [.error, .terminalOutput]),
    Row(
      label: "oh-my-zsh prompt",
      text: """
        ➜  tote git:(main) make
        make: *** No rule to make target 'all'.  Stop.
        """,
      tags: [.error, .terminalOutput]),
    Row(
      label: "Node crash in a shell session",
      text: """
        $ node index.js
        /Users/me/app/index.js:1
        TypeError: x is not a function
            at Object.<anonymous> (/Users/me/app/index.js:1:1)
            at Module._compile (node:internal/modules/cjs/loader:1554:14)
        """,
      tags: [.error, .stackTrace, .terminalOutput]),
    Row(
      label: "ssh denied",
      text: "git@github.com: Permission denied (publickey).",
      tags: [.error]),
  ]

  /// Text that looks a little like the above but must get no tags.
  static let nearMisses: [String] = [
    "We should improve error handling in the app.",
    "No errors found.",
    "Fixed the TypeError in the login form.",
    "The ErrorBoundary component catches errors in its children.",
    "Error handling: best practices for Swift",
    "Errors: 0, warnings: 2",
    "Permission denied for the meeting room, ask facilities.",
    "Meet me at 10:30:45\nor at 11:15:00",
    "    at foo (bar.js:1:2)",
    "  1: apples\n  2: pears",
    "$ 5 for coffee\n$ 3 for tea",
    "$ npm install @sully-build/tote",
    "Total 5 items in the cart",
    "On branch office visit we talked about the plan.",
    "Our ERRORS team meets on Friday",
    "The fatal flaw: nobody read the docs.",
    "Thread 1: Hello everyone, welcome!",
    "#1 priority this week\n#2 priority next week",
    "Panic: the musical, 8pm tonight",
    // Upper-case level words in prose and tickets (review round 1).
    "Priority: CRITICAL",
    "THIS IS A CRITICAL UPDATE\nPlease read.",
    "Reminder: CRITICAL deadline Friday",
    "Status: ERROR in invoice 42, please fix",
    "Meeting notes\n- ERROR budget is 5%\n- ok",
    "I said FATAL ERROR loudly",
    // A number before a level word is not a timestamp (S5 review round 2).
    "3 ERROR codes were found",
    "2024 FATAL accidents fell",
    "Q3 2024 CRITICAL items",
    // Shell names and prompt signs in ordinary text.
    "milk: 2\nfish: salmon",
    "sh: short for shell\nzsh: the Z shell",
    "% This LaTeX file holds chapter 1\n% Written by Dana, edited by Sam",
    "Price list\n$ Apples are cheap",
  ]

  @Test(arguments: samples)
  func tags(_ row: Row) {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: row.text))
    #expect(detection.tags == row.tags)
    #expect(detection.kind == .text)
  }

  @Test(arguments: nearMisses)
  func noTags(_ text: String) {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: text))
    #expect(detection.tags.isEmpty)
  }

  /// Windows line endings from a copied terminal or log keep their tags.
  @Test func crlfLineEndings() {
    let trace =
      "Traceback (most recent call last):\r\n  File \"a.py\", line 1, in <module>\r\nKeyError: 'x'\r\n"
    let session = "$ ls\r\nLICENSE  Sources\r\n"
    let traceTags = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: trace)
    ).tags
    let sessionTags = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: session)
    ).tags
    #expect(traceTags == [.error, .stackTrace])
    #expect(sessionTags == [.terminalOutput])
  }
}

extension AutoTagTests {
  /// Only the start of a copy is scanned, so a trace buried after a long
  /// copy is not found, and the same trace at the start is.
  @Test func onlyTheStartOfALongCopyIsScanned() {
    let trace =
      "Traceback (most recent call last):\n  File \"a.py\", line 1, in <module>\nKeyError: 'x'\n"
    let filler = String(
      repeating: "plain words only\n", count: ContentDetector.scanCharacterLimit / 17 + 1)
    let late = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: filler + trace))
    let early = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: trace + filler))
    #expect(late.tags.isEmpty)
    #expect(early.tags == [.error, .stackTrace])
  }
}
