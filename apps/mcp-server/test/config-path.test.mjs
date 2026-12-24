// Local MCP runs read the operator config. After the Diel Cloud rename the file
// is diel-cloud.yml unless a legacy aeon.yml is still present.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { configPath } from "../dist/skill-executor.js";

test("configPath uses diel-cloud.yml when aeon.yml is gone", () => {
  const dir = mkdtempSync(join(tmpdir(), "diel-config-"));
  try {
    writeFileSync(join(dir, "diel-cloud.yml"), "harness: grok\n");
    assert.equal(configPath(dir), join(dir, "diel-cloud.yml"));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("configPath prefers a legacy aeon.yml while it exists", () => {
  const dir = mkdtempSync(join(tmpdir(), "diel-config-"));
  try {
    writeFileSync(join(dir, "aeon.yml"), "harness: vibe\n");
    writeFileSync(join(dir, "diel-cloud.yml"), "harness: grok\n");
    assert.equal(configPath(dir), join(dir, "aeon.yml"));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
