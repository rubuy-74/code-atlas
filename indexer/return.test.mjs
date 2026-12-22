import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { indexDirectory } from "./index.mjs";
import { evidence } from "./evidence.mjs";

function makeRepo(t, files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "atlas-return-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  for (const [name, lines] of Object.entries(files)) {
    const full = path.join(root, name);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, lines.join("\n") + "\n", "utf8");
  }
  return root;
}

function evidenceFor(index, filePath, symbolName) {
  const file = index.files.find((f) => f.path === filePath);
  assert.ok(file, `missing file ${filePath}`);
  const sym = file.symbols.find((s) => s.name === symbolName);
  assert.ok(sym, `missing symbol ${symbolName} in ${filePath}`);
  return { file, sym, items: evidence(index, sym, file) };
}

test("emits ONE returns item immediately after use for final return this.#method() and this.method()", (t) => {
  const root = makeRepo(t, {
    "queue.ts": [
      "export class SampleQueue {",
      "  #items: string[] = [];",
      "  append(log: string): number {",
      "    this.#items.push(log);",
      "    return this.#trim();",
      "  }",
      "  #trim(): number {",
      "    return this.#deeper();",
      "  }",
      "  #deeper(): number {",
      "    return this.#items.length;",
      "  }",
      "}",
    ],
    "engine.ts": [
      'import { SampleQueue } from "./queue";',
      "export class Engine {",
      "  private queue = new SampleQueue();",
      "  notify(log: string) {",
      "    const dropped = this.queue.append(log);",
      "    return this.format(dropped);",
      "  }",
      "  format(n: number) {",
      "    return this.stringify(n);",
      "  }",
      "  stringify(n: number) {",
      "    return String(n);",
      "  }",
      "}",
    ],
  });

  const idx = indexDirectory(root);
  const { items } = evidenceFor(idx, "engine.ts", "Engine.notify");

  const pushIdx = items.findIndex(
    (i) => i.role === "use" && i.title === "SampleQueue.append"
  );
  assert.notEqual(pushIdx, -1, "expected use for SampleQueue.append");

  const trim = items[pushIdx + 1];
  assert.ok(trim, "expected returns item immediately after append use");
  assert.equal(trim.role, "returns");
  assert.equal(trim.title, "SampleQueue.#trim");
  assert.equal(trim.file.path, "queue.ts");
  assert.equal(trim.start, 7);
  assert.equal(trim.end, 9);
  assert.equal(trim.line, 7);
  assert.equal(trim.anchor, 5);
  assert.ok(trim.file.lines[trim.anchor - 1].includes("return this.#trim()"));

  // Only one hop: #deeper must not be emitted
  assert.equal(
    items.some((i) => i.title === "SampleQueue.#deeper"),
    false
  );

  // Same-class this.method() -> return this.publicMethod()
  const fmtIdx = items.findIndex((i) => i.role === "use" && i.title === "Engine.format");
  assert.notEqual(fmtIdx, -1, "expected use for Engine.format");
  const str = items[fmtIdx + 1];
  assert.equal(str?.role, "returns");
  assert.equal(str?.title, "Engine.stringify");
  assert.equal(str?.file.path, "engine.ts");
  assert.equal(str?.line, 11);
  assert.equal(str?.anchor, 9);
});

test("only emits returns for direct final returned this call and deduplicates", (t) => {
  const root = makeRepo(t, {
    "service.ts": [
      "export class Service {",
      "  nonFinal(x: boolean) {",
      "    if (x) return this.#target();",
      "    return 0;",
      "  }",
      "  wrapped() {",
      "    return this.#target() + 1;",
      "  }",
      "  conditional(x: boolean) {",
      "    return x ? this.#target() : this.#other();",
      "  }",
      "  voidCall() {",
      "    this.#target();",
      "  }",
      "  recursive(): number {",
      "    return this.recursive();",
      "  }",
      "  first() {",
      "    return this.#shared();",
      "  }",
      "  second() {",
      "    return this.#shared();",
      "  }",
      "  #target() { return 1; }",
      "  #other() { return 2; }",
      "  #shared() { return 3; }",
      "  run(x: boolean) {",
      "    this.nonFinal(x);",
      "    this.wrapped();",
      "    this.conditional(x);",
      "    this.voidCall();",
      "    this.recursive();",
      "    this.first();",
      "    this.first();",
      "    this.second();",
      "  }",
      "}",
    ],
  });

  const idx = indexDirectory(root);
  const { items } = evidenceFor(idx, "service.ts", "Service.run");

  const returnsItems = items.filter((i) => i.role === "returns");
  assert.deepEqual(
    returnsItems.map((i) => i.title),
    ["Service.#shared"]
  );

  const firstIdx = items.findIndex((i) => i.role === "use" && i.title === "Service.first");
  assert.equal(items[firstIdx + 1]?.role, "returns");
  assert.equal(items[firstIdx + 1]?.title, "Service.#shared");
});

test("simple getter flag writes are emitted and strings/comments are ignored", (t) => {
  const root = makeRepo(t, {
    "stream.ts": [
      "export class SampleStream {",
      "  #enabled = false;",
      "  get enabled(): boolean {",
      "    return this.#enabled;",
      "  }",
      "  subscribe() {",
      "    this.#enabled = true;",
      "  }",
      "  disable() {",
      "    this.#enabled = false;",
      "  }",
      "  noop() {",
      '    const fake = "this.#enabled = true; return this.#ghost();";',
      "    // this.#enabled = false;",
      "    // return this.#ghost();",
      "    return fake;",
      "  }",
      "  #ghost() {",
      "    return 0;",
      "  }",
      "}",
    ],
    "engine.ts": [
      'import { SampleStream } from "./stream";',
      "export class Engine {",
      "  readonly stream = new SampleStream();",
      "  notify() {",
      '    const note = "this.stream.subscribe(); this.stream.disable();";',
      "    // this.stream.subscribe();",
      "    if (!this.stream.enabled) return note;",
      "    return this.stream.noop();",
      "  }",
      "}",
    ],
  });

  const idx = indexDirectory(root);
  const { items } = evidenceFor(idx, "engine.ts", "Engine.notify");

  // Simple getter use + 1-hop writes to this.#enabled
  const useTitles = items.filter((i) => i.role === "use").map((i) => i.title);
  assert.deepEqual(useTitles, ["SampleStream.enabled", "SampleStream.noop"]);

  const stateWrites = items.filter((i) => i.role === "state" && i.file.path === "stream.ts");
  assert.deepEqual(
    stateWrites.map((i) => ({ title: i.title, line: i.line, anchor: i.anchor })),
    [
      { title: "SampleStream.subscribe", line: 7, anchor: 7 },
      { title: "SampleStream.disable", line: 10, anchor: 7 },
    ]
  );

  // Comments/strings in noop() and notify() must not produce returns, state, or use
  assert.equal(items.some((i) => i.role === "returns"), false);
  assert.equal(stateWrites.some((i) => i.title === "SampleStream.noop"), false);
});
