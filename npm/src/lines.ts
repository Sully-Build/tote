// Splits a byte stream into protocol lines (one JSON message per line,
// protocol/tote.schema.json). Works on bytes so a read that ends inside a
// multi-byte UTF-8 character is never decoded half. Lines are capped, so a
// helper bug that never writes "\n" cannot grow the host's memory without end.

/** One complete line, or a marker that a line went over the cap and was dropped. */
export type LineItem = { line: string } | { tooLong: true };

export class LineReader {
  readonly #maxLineBytes: number;
  #pending: Buffer[] = [];
  #pendingBytes = 0;
  #skipping = false;

  constructor(maxLineBytes: number) {
    this.#maxLineBytes = maxLineBytes;
  }

  push(chunk: Buffer): LineItem[] {
    const items: LineItem[] = [];
    let rest = chunk;
    for (
      let newline = rest.indexOf(0x0a);
      newline !== -1;
      newline = rest.indexOf(0x0a)
    ) {
      const part = rest.subarray(0, newline);
      rest = rest.subarray(newline + 1);
      if (this.#skipping) {
        this.#skipping = false;
        continue;
      }
      if (this.#pendingBytes + part.length > this.#maxLineBytes) {
        this.#clear();
        items.push({ tooLong: true });
        continue;
      }
      this.#pending.push(part);
      const line = this.#take();
      if (line !== "") items.push({ line });
    }
    if (this.#skipping || rest.length === 0) return items;
    if (this.#pendingBytes + rest.length > this.#maxLineBytes) {
      this.#clear();
      this.#skipping = true;
      items.push({ tooLong: true });
      return items;
    }
    // Copy: the stream may reuse the chunk's memory.
    this.#pending.push(Buffer.from(rest));
    this.#pendingBytes += rest.length;
    return items;
  }

  #take(): string {
    const text = Buffer.concat(this.#pending).toString("utf8");
    this.#clear();
    return text.endsWith("\r") ? text.slice(0, -1) : text;
  }

  #clear(): void {
    this.#pending = [];
    this.#pendingBytes = 0;
  }
}
