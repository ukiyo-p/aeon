import { describe, it } from "node:test";
import { strict as assert } from "node:assert";

import { listRuns, type GhRunListItem, type RunPageFetcher } from "./runs";

function run(id: number, event: string, name: string): GhRunListItem {
  return {
    databaseId: id,
    name,
    status: "completed",
    conclusion: "success",
    createdAt: "2026-12-29T19:25:35Z",
    url: `https://example.test/runs/${id}`,
    displayTitle: name,
    event,
  };
}

function historyFetcher(history: GhRunListItem[]): { fetchPage: RunPageFetcher; asked: number[] } {
  const asked: number[] = [];
  const fetchPage: RunPageFetcher = (limit) => {
    asked.push(limit);
    return history.slice(0, limit);
  };
  return { fetchPage, asked };
}

describe("listRuns", () => {
  it("applies the limit after dropping CI runs", () => {
    const history = [
      ...Array.from({ length: 100 }, (_, i) => run(i + 1, "pull_request", "CI Gate")),
      run(200, "workflow_dispatch", "skill: pr-review"),
      ...Array.from({ length: 29 }, (_, i) => run(201 + i, "workflow_dispatch", `skill: run-${i}`)),
    ];
    const { fetchPage, asked } = historyFetcher(history);

    const runs = listRuns(30, fetchPage);

    assert.equal(runs.length, 30);
    assert.equal(runs[0]?.workflow, "skill: pr-review");
    assert.equal(runs[29]?.workflow, "skill: run-28");
    assert.deepEqual(asked, [100, 200]);
  });

  it("does not count Sync from upstream toward the limit", () => {
    const history = [
      run(1, "schedule", "Sync from upstream"),
      run(2, "workflow_dispatch", "skill: heartbeat"),
      run(3, "repository_dispatch", "scheduler: cron"),
    ];
    const { fetchPage } = historyFetcher(history);

    const runs = listRuns(2, fetchPage);

    assert.deepEqual(
      runs.map((item) => item.workflow),
      ["skill: heartbeat", "scheduler: cron"],
    );
  });

  it("returns the filtered runs when history ends before the limit", () => {
    const history = [run(1, "push", "ci-apps"), run(2, "workflow_dispatch", "skill: digest")];
    const { fetchPage, asked } = historyFetcher(history);

    const runs = listRuns(30, fetchPage);

    assert.deepEqual(
      runs.map((item) => item.workflow),
      ["skill: digest"],
    );
    assert.deepEqual(asked, [100]);
  });
});
