import Testing

@testable import ToteCore

/// Source code in common languages is `.code` with the `code` tag. Prose,
/// lists and messages that share a few symbols with code stay `.text`.
struct CodeDetectionTests {
  struct Row: CustomTestStringConvertible, Sendable {
    let label: String
    let text: String
    var testDescription: String { label }
  }

  static let code: [Row] = [
    Row(
      label: "Swift",
      text: """
        import SwiftUI

        struct ContentView: View {
          @State private var count = 0

          var body: some View {
            Button("Tap") { count += 1 }
          }
        }
        """),
    Row(
      label: "TypeScript",
      text: """
        export function startTote(options: ToteOptions): Tote {
          const child = spawn(options.helperPath, [], { stdio: "pipe" });
          return new Tote(child);
        }
        """),
    Row(
      label: "Python",
      text: """
        def parse(value):
            if not value:
                return None
            for part in value.split(","):
                print(part)
        """),
    Row(
      label: "Go",
      text: """
        package main

        import "fmt"

        func main() {
        \tfmt.Println("hello")
        }
        """),
    Row(
      label: "Rust",
      text: """
        fn main() {
            let v = vec![1, 2, 3];
            println!("{:?}", v);
        }
        """),
    Row(
      label: "CSS",
      text: """
        .card {
          border-radius: 12px;
          background: #000;
        }
        """),
    Row(
      label: "HTML",
      text: """
        <div class="card">
          <img src="cat.png" alt="A cat">
        </div>
        """),
    Row(
      label: "SQL, one line",
      text: "SELECT id, text FROM clips WHERE kind = 'code' ORDER BY copied_at DESC;"),
    Row(
      label: "SQL, no semicolon",
      text: "SELECT name FROM users"),
    Row(label: "JavaScript, one line", text: "const total = items.reduce((a, b) => a + b, 0);"),
    Row(label: "Swift import, one line", text: "import Foundation"),
    Row(label: "call, one line", text: "print(value)"),
    Row(
      label: "shell script",
      text: """
        #!/usr/bin/env bash
        set -euo pipefail
        for f in *.txt; do
          echo "$f"
        done
        """),
    Row(
      label: "JavaScript object (not JSON)",
      text: """
        module.exports = {
          semi: false,
          singleQuote: true,
        };
        """),
  ]

  static let prose: [Row] = [
    Row(label: "sentence", text: "Can you send me the report by Friday?"),
    Row(
      label: "email",
      text: """
        Hi Sam,

        Thanks for the update; I'll look at it today.

        Best,
        Sully
        """),
    Row(label: "markdown list", text: "- milk\n- eggs\n- bread"),
    Row(label: "let me know", text: "let me know when you are free"),
    Row(label: "return as a verb", text: "Return the form by Monday (the 8th)."),
    Row(label: "for as a word", text: "for you, anything"),
    Row(label: "Import as a word", text: "Import the data first."),
    Row(label: "a shell command from docs", text: "$ npm install @sully-build/tote"),
    Row(label: "email address", text: "hello@example.com"),
    Row(label: "file name", text: "index.js"),
    Row(label: "version", text: "v1.2.3"),
    Row(
      label: "notes with one code-ish line",
      text: """
        Meeting notes
        We agreed x = 5 is fine for now.
        Next steps: ship it and tell the team.
        Ask Dana about the budget.
        """),
    Row(label: "sentence with a colon", text: "Note: the office is closed tomorrow."),
    Row(label: "arrow in prose", text: "Paris -> London -> Berlin, then home."),
    Row(label: "Japanese", text: "東京で会いましょう。"),
  ]

  @Test(arguments: code)
  func isCode(_ row: Row) {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: row.text))
    #expect(detection == Detection(kind: .code, tags: [.code]))
  }

  @Test(arguments: prose)
  func isNotCode(_ row: Row) {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: row.text))
    #expect(detection.kind == .text)
    #expect(!detection.tags.contains(.code))
  }

  /// Code copied from an editor often comes with rich text first (Xcode,
  /// VS Code). It is still code.
  @Test func codeFromAnEditorWithRichText() {
    let detection = ContentDetector.detect(
      DetectionInput(
        types: ["public.rtf", "public.utf8-plain-text"],
        text: "let x = 1\nlet y = x + 1\nprint(y)"))
    #expect(detection.kind == .code)
  }
}
