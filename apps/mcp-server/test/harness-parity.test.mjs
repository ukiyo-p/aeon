import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { HARNESSES, resolveHarness } from "../dist/skill-executor.js";

const manifest = JSON.parse(readFileSync(new URL("../../../harness-adapter/harnesses.json", import.meta.url), "utf8"));
const ids = manifest.harnesses.map(h => h.id);

test("every shipped adapter is selectable through MCP", () => {
  assert.deepEqual([...HARNESSES].sort(), [...ids].sort());
});

test("Droid and Qwen keep their requested provider and invalid names fall back", t => {
  const root = mkdtempSync(join(tmpdir(), "diel-cloud-parity-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  for (const name of ["DIELCLOUD_HARNESS", "AEON_HARNESS", "DIELCLOUD_CONFIG", "AEON_YML_PATH", "AEON_YML"]) {
    const old = process.env[name];
    t.after(() => {
      if (old === undefined) delete process.env[name];
      else process.env[name] = old;
    });
    delete process.env[name];
  }
  writeFileSync(
    join(root, "diel-cloud.yml"),
    'harness: droid\nskills:\n  sample: { enabled: false, harness: "qwen" }\n',
  );
  assert.equal(resolveHarness(root), "droid");
  assert.equal(resolveHarness(root, "sample"), "qwen");
  process.env.DIELCLOUD_HARNESS = "DROID";
  assert.equal(resolveHarness(root, "sample"), "droid");
  process.env.DIELCLOUD_HARNESS = "unknown";
  assert.equal(resolveHarness(root, "sample"), "claude");
});
