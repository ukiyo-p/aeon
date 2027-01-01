'use strict';

// Fixture tests for the checkout-ordering invariant in validate-config.js.
//   node --test scripts/validate-config.test.js
//
// The run workflow deliberately has no unconditional checkout (it checks out on
// the issues path and again on the scheduled path). These fixtures pin the real
// invariant: the skill-run step must be preceded by a checkout whose condition
// covers it - and guard against a regression to the old "unconditional & first"
// rule, which false-failed on the live workflow.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { skillConditionedSteps,
  analyzeCheckout, resolveWorkflowPath, collectReactiveRefs, validateWhen, validateChainWhen, validateSchedule, dowToNumbers, collectSchedules, collectSkillEntries, analyzeSkillKeys, suggestSkillKey, readSkillHooks, readSkillHooksBatch, analyzeSkillHooks, skillLockNames,
} = require('./validate-config.js');

// Build a throwaway skills tree so analyzeSkillHooks can be pointed at fixtures
// instead of the repo's 96 real skills.
const hookTree = (skills, lock) => {
  const root = fs.mkdtempSync(path.join(require('os').tmpdir(), 'vc-hooks-'));
  for (const [name, body] of Object.entries(skills)) {
    fs.mkdirSync(path.join(root, 'skills', name), { recursive: true });
    fs.writeFileSync(path.join(root, 'skills', name, 'SKILL.md'), `---\nname: ${name}\n${body}\n---\nbody\n`);
  }
  fs.mkdirSync(path.join(root, 'scripts'), { recursive: true });
  if (lock) fs.writeFileSync(path.join(root, 'skills.lock'), lock);
  return root;
};

// The shipped root config, through the same resolver the validator uses
// (diel-cloud.yml upstream; legacy aeon.yml on a fork that still has it).
const CONFIG_PATH = require('./validate-config.js').resolveConfigPath(path.resolve(__dirname, '..'), {}, []);

// Wrap an indented steps body in a minimal single-job workflow.
const wf = (steps) => `name: run
on: { schedule: [{ cron: '0 * * * *' }] }
jobs:
  run:
    runs-on: ubuntu-latest
    steps:
${steps}`;

test('PASS: conditional checkout covers a run step with the same condition', () => {
  const r = analyzeCheckout(wf(
`      - name: Determine skill
        id: skill
        run: echo hi
      - name: Checkout repo
        if: steps.work.outputs.mode != ''
        uses: actions/checkout@v7
      - name: Run
        id: run
        if: steps.work.outputs.mode != ''
        run: claude`));
  assert.equal(r.ok, true, r.line);
});

test("PASS: a checkout whose condition leads the run step's && chain covers it", () => {
  const r = analyzeCheckout(wf(
`      - name: Checkout repo
        if: steps.work.outputs.mode != ''
        uses: actions/checkout@v7
      - name: Run
        id: run
        if: steps.work.outputs.mode != '' && steps.skill_pre.outputs.skip != 'true'
        run: claude`));
  assert.equal(r.ok, true, r.line);
});

test('FAIL: an || in the run condition breaks the conjunct cover', () => {
  const r = analyzeCheckout(wf(
`      - name: Checkout repo
        if: steps.work.outputs.mode != ''
        uses: actions/checkout@v7
      - name: Run
        id: run
        if: steps.work.outputs.mode != '' && inputs.a || inputs.b
        run: claude`));
  assert.equal(r.ok, false);
  assert.match(r.line, /does not cover/);
});

test('PASS: an unconditional checkout covers any run step', () => {
  const r = analyzeCheckout(wf(
`      - name: Checkout repo
        uses: actions/checkout@v7
      - name: Run
        id: run
        if: steps.work.outputs.mode != ''
        run: claude`));
  assert.equal(r.ok, true, r.line);
});

test("FAIL: the run step's condition is not covered by the preceding checkout", () => {
  const r = analyzeCheckout(wf(
`      - name: Checkout repo
        if: github.event_name == 'issues'
        uses: actions/checkout@v7
      - name: Run
        id: run
        if: steps.work.outputs.mode != ''
        run: claude`));
  assert.equal(r.ok, false);
  assert.match(r.line, /does not cover/);
});

test('FAIL: checkout appears after the run step (ordering)', () => {
  const r = analyzeCheckout(wf(
`      - name: Run
        id: run
        if: steps.work.outputs.mode != ''
        run: claude
      - name: Checkout repo
        if: steps.work.outputs.mode != ''
        uses: actions/checkout@v7`));
  assert.equal(r.ok, false);
  assert.match(r.line, /no checkout step before it/);
});

test('FAIL: no checkout step at all', () => {
  const r = analyzeCheckout(wf(
`      - name: Run
        id: run
        run: claude`));
  assert.equal(r.ok, false);
  assert.match(r.line, /no checkout step/);
});

test('FAIL: the skill-run step cannot be located', () => {
  const r = analyzeCheckout(wf(
`      - name: Checkout repo
        uses: actions/checkout@v7
      - name: Do a thing
        run: echo hi`));
  assert.equal(r.ok, false);
  assert.match(r.line, /could not locate the skill-run step/);
});

// Regression guard: the live workflow (two conditional checkouts by design) must
// PASS. The old "unconditional & first" rule false-failed here once the if:
// detection actually worked.
test('PASS: the live run workflow (diel-cloud.yml, or legacy aeon.yml)', () => {
  const wfPath = resolveWorkflowPath(path.resolve(__dirname, '..', '.github', 'workflows'));
  const r = analyzeCheckout(fs.readFileSync(wfPath, 'utf8'));
  assert.equal(r.ok, true, r.line);
});

// --- Check 4: reactive-trigger reference + condition parsing ---

// A reactive: block with one target, one wildcard source, and a valid condition.
const reactiveBlock = (body) => `reactive:
${body}
chains:
  # example
`.split('\n');

test('collectReactiveRefs: parses target, on: source, and when:', () => {
  const r = collectReactiveRefs(reactiveBlock(
`  skill-repair:
    trigger:
      - { on: "*", when: "consecutive_failures >= 3" }
  autoresearch:
    trigger:
      - { on: skill-health, when: "last_status = success" }`));
  assert.deepEqual(r.targets.map((t) => t.name), ['skill-repair', 'autoresearch']);
  assert.deepEqual(r.sources.map((s) => s.name), ['*', 'skill-health']);
  assert.deepEqual(r.conditions.map((c) => c.when), ['consecutive_failures >= 3', 'last_status = success']);
});

test('collectReactiveRefs: ignores commented-out example rows', () => {
  const r = collectReactiveRefs(reactiveBlock(
`  # skill-repair:
  #   trigger:
  #     - { on: "*", when: "consecutive_failures >= 3" }`));
  assert.equal(r.targets.length, 0);
  assert.equal(r.sources.length, 0);
  assert.equal(r.conditions.length, 0);
});

test('collectReactiveRefs: checks every rule on a line and unquoted block conditions', () => {
  const r = collectReactiveRefs(reactiveBlock(
`  fixer: { trigger: [{ on: "first", when: "last_status = failed" }, { on: 'second', when: 'success_rate < 80' }] }
  notifier:
    trigger:
      - on: third
        when: consecutive_failures >= 3 and last_status = success # unsupported
      - { on: fourth, when: "" }`));
  assert.deepEqual(r.sources.map((s) => s.name), ['first', 'second', 'third', 'fourth']);
  assert.deepEqual(r.conditions.map((c) => [c.lineNum, validateWhen(c.when)]),
    [[2, true], [2, false], [6, false], [7, false]]);
});

test('collectReactiveRefs: reads a value written below its key', () => {
  const r = collectReactiveRefs(reactiveBlock(
`  fixer:
    trigger:
      - on: >-
          first
        when: >-
          consecutive_failures
          >= 3
      - when:
          "last_status = failed"
        on: second
      - on: third
        when: | # unsupported
          success_rate < 0.5
          and last_status = failed
      - on: fourth
        when:`));
  assert.deepEqual(r.sources.map((s) => s.name), ['first', 'second', 'third', 'fourth']);
  assert.deepEqual(r.conditions.map((c) => c.when),
    ['consecutive_failures >= 3', 'last_status = failed', 'success_rate < 0.5 and last_status = failed', '']);
  assert.deepEqual(r.conditions.map((c) => validateWhen(c.when)), [true, true, false, false]);
});

test('validateWhen: success_rate is a fraction', () => {
  for (const value of ['0', '0.01', '1', '1.000']) assert.equal(validateWhen('success_rate >= ' + value), true);
  for (const value of ['80', '1.001', '0.1.2', '00.2']) assert.equal(validateWhen('success_rate < ' + value), false);
});

test('validateWhen: accepts the three documented condition forms', () => {
  assert.equal(validateWhen('consecutive_failures >= 3'), true);
  assert.equal(validateWhen('last_status = success'), true);
  assert.equal(validateWhen('success_rate < 0.5'), true);
  assert.equal(validateWhen('success_rate >= 0.9'), true);
});

test('validateWhen: rejects malformed / unsupported conditions', () => {
  assert.equal(validateWhen('score > abc'), false);
  assert.equal(validateWhen('consecutive_failures > 3'), false); // only >= supported
  assert.equal(validateWhen('success_rate = 0.5'), false);       // no = for rate
  assert.equal(validateWhen('last_status = 5'), false);          // value not [a-z]+
  assert.equal(validateWhen(''), false);
});

// Commented reactive examples are ignored; uncommented refs are collected.
// This fork enables reactive rules in diel-cloud.yml, so do not assert the
// live config is empty - pin the parser on a synthetic fixture instead.
test('collectReactiveRefs: ignores commented examples and collects live refs', () => {
  const lines = [
    'reactive:',
    '  # ignored:',
    '  heartbeat:',
    '    trigger:',
    '      - { on: score, when: "score > 5" }',
  ];
  const r = collectReactiveRefs(lines);
  assert.deepEqual(r.targets.map((t) => t.name), ['heartbeat']);
  assert.deepEqual(r.sources.map((s) => s.name), ['score']);
  assert.deepEqual(r.conditions.map((c) => c.when), ['score > 5']);
});

// --- Check 5: chain when: expression syntax ---

test('validateChainWhen: accepts score ordering and string equality', () => {
  assert.equal(validateChainWhen('score > 5'), true);
  assert.equal(validateChainWhen('score <= 5'), true);
  assert.equal(validateChainWhen('score >= 10'), true);
  assert.equal(validateChainWhen('verdict == pass'), true);
  assert.equal(validateChainWhen('verdict != fail'), true);
});

test('validateChainWhen: rejects malformed and non-integer ordering', () => {
  assert.equal(validateChainWhen('score > abc'), false); // ordering needs integer
  assert.equal(validateChainWhen('score is big'), false); // no valid operator
  assert.equal(validateChainWhen('score >'), false);      // no value
  assert.equal(validateChainWhen('> 5'), false);          // no key
  assert.equal(validateChainWhen(''), false);
});

test('validateSchedule: names must be range endpoints or list items', () => {
  for (const bad of ['0 9 * JAN0 *', '0 9 * * SUNMON', '0 9 * * */MON', '0 9 * * MON-FRI,']) {
    assert.ok(validateSchedule(bad), bad);
  }
  assert.equal(validateSchedule('0 9 * 9-NOV MON,WED-FRI/2'), null);
});

test('validateSchedule: accepts cron forms scripts/cron-due.sh can fire', () => {
  for (const ok of [
    'workflow_dispatch', 'reactive', '0 8 * * *', '*/30 * * * *', '15 6,14,18 * * *',
    '0 9-17/2 * * *', '0-10/5,30 9 * * *', '0 0 13 * 5', '0 10 * * 7', '05 08 * * *',
    '0 10 * * MON-FRI', '0 0 1 jul *', '0 9 * * SAT-SUN', '0 9 * * fri-sun', '0 9 * * SUN',
    '0 9 * * MON-SUN', '0 9 * * SUN-SUN', '0 9 * * 0-SUN', '0 9 * * SAT-SUN/1', '0 9 * * MON,SUN',
  ]) {
    assert.equal(validateSchedule(ok), null, ok);
  }
});

test('validateSchedule: rejects schedules cron-due.sh would never fire', () => {
  for (const bad of ['*/0 * * * *', '61 * * * *', '0 24 * * *', '0 0 0 * *', '0 0 * 13 *',
    '0 0 * * 8', '0 9 * * SUN-SAT-SUN', '0 0 * * * *', '0 8 * *', '0 x * * *', '10-5 * * * *', 'daily']) {
    assert.notEqual(validateSchedule(bad), null, bad);
  }
});

test('dowToNumbers: SUN ends a range as 7 only when the range does not start on Sunday', () => {
  assert.equal(dowToNumbers('SAT-SUN'), '6-7');
  assert.equal(dowToNumbers('fri-sun'), '5-7');
  assert.equal(dowToNumbers('MON-SUN'), '1-7');
  assert.equal(dowToNumbers('SAT-SUN/1'), '6-7/1');
  assert.equal(dowToNumbers('SUN-SUN'), '0-0'); // Sunday only, not 0-7 (every day)
  assert.equal(dowToNumbers('0-SUN'), '0-0');   // Sunday only
  assert.equal(dowToNumbers('MON,SUN-SUN'), '1,0-0');
  assert.equal(dowToNumbers('SUN'), '0');
  assert.equal(dowToNumbers('MON,SUN'), '1,0');
  assert.equal(dowToNumbers('SUN-SAT'), '0-6');
});

test('collectSchedules: reads skills + chains schedules and skips comments', () => {
  const lines = [
    'skills:',
    '  a: { enabled: true, schedule: "0 8 * * *" }',
    '  b:',
    '    schedule: \'*/0 * * * *\'',
    'chains:',
    '  c:',
    '    schedule: "workflow_dispatch"',
    '  # d:',
    '  #   schedule: "bogus"',
    'model: x',
  ];
  assert.deepEqual(collectSchedules(lines).map((s) => s.schedule), ['0 8 * * *', '*/0 * * * *', 'workflow_dispatch']);
});

test('collectSchedules: skip empty schedules in block and flow entries', () => {
  const lines = [
    'skills:',
    '  digest:',
    '    schedule:',
    '  weekly: { schedule: "" }',
    'chains:',
    '  reports:',
    '    schedule: # not scheduled',
  ];
  assert.deepEqual(collectSchedules(lines), []);
});

test('collectSchedules: validate schedules under YAML anchors', () => {
  const lines = [
    'skills:',
    '  digest: &d',
    '    schedule: 0 9 * * MON,8',
    '  weekly: &w !!map { schedule: "0 9 * * MON" }',
  ];
  const schedules = collectSchedules(lines);
  assert.deepEqual(schedules, [
    { schedule: '0 9 * * MON,8', lineNum: 3 },
    { schedule: '0 9 * * MON', lineNum: 4 },
  ]);
  assert.match(validateSchedule(schedules[0].schedule), /day-of-week value out of range/);
});

test('collectSchedules: four-space entries keep sibling schedules and skip nested keys', () => {
  const lines = [
    'chains:',
    '    reports:',
    '      schedule: 0 25 * * *',
    '      steps:',
    '        - skill: digest',
    '          schedule: ignored',
    '    weekly:',
    '      schedule: workflow_dispatch',
  ];
  const schedules = collectSchedules(lines);
  assert.deepEqual(schedules, [
    { schedule: '0 25 * * *', lineNum: 3 },
    { schedule: 'workflow_dispatch', lineNum: 8 },
  ]);
  assert.match(validateSchedule(schedules[0].schedule), /hour value out of range/);
});

test('collectSchedules: block cron lists keep every value, including invalid ones', () => {
  const lines = [
    'skills:',
    '  digest:',
    '    schedule: 15 6,14,18 * * MON,WED # three runs on each day',
    'chains:',
    '  reports:',
    '    schedule: 0 9 * * MON,8',
    '    steps:',
    '      - { skill: digest, var: "schedule: ignored" }',
  ];
  const schedules = collectSchedules(lines);
  assert.deepEqual(schedules, [
    { schedule: '15 6,14,18 * * MON,WED', lineNum: 3 },
    { schedule: '0 9 * * MON,8', lineNum: 6 },
  ]);
  assert.equal(validateSchedule(schedules[0].schedule), null);
  assert.match(validateSchedule(schedules[1].schedule), /day-of-week value out of range/);
});

test('collectSchedules: only direct keys count in flow maps and comments', () => {
  const lines = [
    'skills:',
    '  a: { var: "schedule: ignored", schedule: "0 6,18 * * *", enabled: true }',
    '  b: { enabled: false } # schedule: ignored',
    'chains:',
    '  "daily.report": { steps: [{ skill: a, var: "schedule: ignored" }],',
    '                    enabled: true, # }',
    '                    schedule: workflow_dispatch }',
  ];
  assert.deepEqual(collectSchedules(lines), [
    { schedule: '0 6,18 * * *', lineNum: 2 },
    { schedule: 'workflow_dispatch', lineNum: 7 },
  ]);
});

test('the live config has only valid schedules', () => {
  const lines = fs.readFileSync(CONFIG_PATH, 'utf8').split('\n');
  const bad = collectSchedules(lines).filter((s) => validateSchedule(s.schedule) !== null);
  assert.deepEqual(bad, []);
});

// --- Check 7: skill entry keys ---

const skillsBlock = (body, tail = '') => `skills:
${body}
${tail}`;
const validatorPath = path.join(__dirname, 'validate-config.js');

test('FAIL: an unknown skill key names the key and suggests the near miss', () => {
  const problems = analyzeSkillKeys(skillsBlock('  digest: { enabld: true, schedule: "0 14 * * *" }').split('\n'));
  assert.equal(problems.length, 1);
  assert.match(problems[0], /"digest" \(line 2\) has unknown key "enabld" \(did you mean "enabled"\?\)/);
});

test('FAIL: an unknown key with no close match lists the known keys instead', () => {
  const problems = analyzeSkillKeys(skillsBlock('  digest: { enabled: false, schedule: "0 14 * * *", timeout: 30 }').split('\n'));
  assert.equal(problems.length, 1);
  assert.match(problems[0], /unknown key "timeout" \(known keys: enabled, schedule, var, model, harness, attest\)/);
});

test('suggestSkillKey: transposition and one-letter typos resolve, unrelated names do not', () => {
  assert.equal(suggestSkillKey('shedule'), 'schedule');
  assert.equal(suggestSkillKey('modle'), 'model');
  assert.equal(suggestSkillKey('vars'), 'var');
  assert.equal(suggestSkillKey('Enabled'), 'enabled');
  assert.equal(suggestSkillKey('timeout'), null);
});

test('PASS: known keys in one-line, multi-line flow and block entries', () => {
  const lines = skillsBlock(`  a: { enabled: true, schedule: "0 8 * * *", var: "x, y: {z} # not a comment" } # trailing
  b: { enabled: false,
       schedule: "0 9 * * *", model: "claude-haiku-5-5",
       harness: "grok" }
  c:
    enabled: true
    schedule: "0 10 * * *"
    attest: false`).split('\n');
  assert.deepEqual(analyzeSkillKeys(lines), []);
  const keys = collectSkillEntries(lines).map((e) => e.keys.map((k) => k.key));
  assert.deepEqual(keys, [['enabled', 'schedule', 'var'], ['enabled', 'schedule', 'model', 'harness'], ['enabled', 'schedule', 'attest']]);
});

test('an unknown key on a continuation line is reported on its own line', () => {
  const lines = skillsBlock(`  b: { enabled: false,
       schedule: "0 9 * * *",
       modle: "claude-haiku-5-5" }`).split('\n');
  const problems = analyzeSkillKeys(lines);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /\(line 4\) has unknown key "modle" \(did you mean "model"\?\)/);
});

test('a block entry with a misspelled key is flagged', () => {
  const problems = analyzeSkillKeys(skillsBlock('  c:\n    enabled: true\n    shedule: "0 10 * * *"').split('\n'));
  assert.ok(problems.some((p) => /unknown key "shedule" \(did you mean "schedule"\?\)/.test(p)));
});

test('FAIL: enabled: true with no schedule and no other trigger never runs', () => {
  const problems = analyzeSkillKeys(skillsBlock('  digest: { enabled: true, var: "" }').split('\n'));
  assert.equal(problems.length, 1);
  assert.match(problems[0], /"digest" \(line 2\) is enabled: true but has no schedule:/);
});

test('PASS: an enabled skill without a schedule is fine as a reactive target or chain step', () => {
  const lines = `skills:
  repair: { enabled: true }
  feature: { enabled: true }
  cold: { enabled: false }
reactive:
  repair:
    trigger:
      - { on: "*", when: "consecutive_failures >= 3" }
chains:
  ship:
    schedule: "workflow_dispatch"
    steps:
      - { skill: feature }`.split('\n');
  assert.deepEqual(analyzeSkillKeys(lines), []);
});

test('a consumed input still needs its own trigger', () => {
  const lines = `skills:
  digest: { enabled: true }
  report: { enabled: true }
chains:
  morning:
    steps:
      - { skill: report, consume: [digest] }`.split('\n');
  const errors = analyzeSkillKeys(lines);
  assert.equal(errors.length, 1);
  assert.match(errors[0], /"digest".*has no schedule/);
});

test('parallel steps dispatch every member and ignore comments and variable text', () => {
  const lines = `skills:
  first: { enabled: true }
  second: { enabled: true }
  third: { enabled: true }
  fourth: { enabled: true }
  absent: { enabled: true }
chains:
  morning:
    steps:
      - parallel:
          - "first"
          # another producer
          - second
      - { parallel: [third,
                     'fourth'] }
      - { skill: report, var: "use skill: absent" } # parallel: [absent]`.split('\n');
  const errors = analyzeSkillKeys(lines);
  assert.equal(errors.length, 1);
  assert.match(errors[0], /"absent".*has no schedule/);
});

test('a list on the next line and a single name count as parallel steps', () => {
  const lines = `skills:
  first: { enabled: true }
  second: { enabled: true }
  third: { enabled: true }
  fourth: { enabled: true }
  input: { enabled: true }
chains:
  morning:
    steps:
      - parallel:
          [first, second]
      - parallel: third
      - { parallel: "fourth", consume: input }`.split('\n');
  const errors = analyzeSkillKeys(lines);
  assert.equal(errors.length, 1);
  assert.match(errors[0], /"input".*has no schedule/);
});

test('the validator checks multiline consumed inputs and reports their own line', () => {
  const root = fs.mkdtempSync(path.join(require('os').tmpdir(), 'vc-refs-'));
  try {
    const filename = path.join(root, 'diel-cloud.yml');
    fs.writeFileSync(filename, `chains:
  morning:
    steps:
      - skill: feature
        consume:
          - missing-input
      - parallel: [feature,
                   missing-producer]`);
    const r = spawnSync(process.execPath, [path.join(__dirname, 'validate-config.js'), filename], { encoding: 'utf8' });
    assert.equal(r.status, 1);
    assert.match(r.stdout + r.stderr, /"missing-input" \(line 6\)/);
    assert.match(r.stdout + r.stderr, /"missing-producer" \(line 8\)/);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('PASS: a quoted chain step, a commented reactive target and a flow-form target all count as triggers', () => {
  const lines = `skills:
  feature: { enabled: true }
  notify-operator: { enabled: true }
  repair: { enabled: true }
reactive:
  notify-operator:                 # any skill you want to run on failure
    trigger:
      - { on: digest, when: "consecutive_failures >= 1" }
  repair: { trigger: [ { on: "*", when: "consecutive_failures >= 3" } ] }
chains:
  ship:
    schedule: "workflow_dispatch"
    steps:
      - { skill: "feature" }`.split('\n');
  assert.deepEqual(analyzeSkillKeys(lines), []);
  const r = collectReactiveRefs(lines);
  assert.deepEqual(r.targets.map((t) => t.name), ['notify-operator', 'repair']);
  assert.deepEqual(r.sources.map((s) => s.name), ['digest', '*']);
});

test("PASS: a doubled '' inside a single-quoted var is an escaped quote, not the end of the string", () => {
  const lines = skillsBlock(`  a: { enabled: true, schedule: "0 8 * * *", var: 'it''s, x: y' }
  b: { enabled: true, schedule: "0 9 * * *", var: 'it''s #1' }
  c: { enabled: true, schedule: "0 10 * * *" }`).split('\n');
  assert.deepEqual(analyzeSkillKeys(lines), []);
  assert.deepEqual(collectSkillEntries(lines).map((e) => e.name), ['a', 'b', 'c']);
  assert.equal(collectSkillEntries(lines)[1].keys.find((k) => k.key === 'var').value, "it''s #1");
});

test('PASS: workflow_dispatch is the explicit on-demand spelling and is not flagged', () => {
  assert.deepEqual(analyzeSkillKeys(skillsBlock('  tx-explain: { enabled: true, schedule: "workflow_dispatch" }').split('\n')), []);
});

test('the real config has no skill key problems', () => {
  const lines = fs.readFileSync(CONFIG_PATH, 'utf8').split('\n');
  assert.deepEqual(analyzeSkillKeys(lines), []);
});

test('the real config makes validate-config.js exit 0 with a skill-keys PASS line', () => {
  const r = spawnSync(process.execPath, [validatorPath], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stdout);
  assert.match(r.stdout, /^PASS skill-keys: /m);
  assert.match(r.stdout, /config: CLEAN/);
});

// Reproduction of the reported bug: every key and value misspelled on the real
// auto-merge line used to leave the validator CLEAN while dropping the skill from
// the schedule.
test('FAIL: the misspelled real auto-merge entry names both bad keys', () => {
  const lines = fs.readFileSync(CONFIG_PATH, 'utf8').split('\n');
  const at = lines.findIndex((l) => l.startsWith('  auto-merge:'));
  assert.notEqual(at, -1, 'auto-merge entry not found in ' + path.basename(CONFIG_PATH));
  lines[at] = '  auto-merge: { enabld: true, shedule: "0 14 * * *", harness: "claud", model: "claude-sonet" }';
  const problems = analyzeSkillKeys(lines);
  assert.equal(problems.length, 2, problems.join('\n'));
  assert.match(problems[0], /"auto-merge" .* unknown key "enabld" \(did you mean "enabled"\?\)/);
  assert.match(problems[1], /"auto-merge" .* unknown key "shedule" \(did you mean "schedule"\?\)/);
});

// --- Diel Cloud bridge: config name resolver and alias-aware skill refs ---
const { resolveConfigPath, configNames, skillExists } = require('./validate-config.js');

test('resolveConfigPath: argv, env override, legacy wins, new name when alone', () => {
  const { legacy, next } = configNames();
  assert.notEqual(legacy, next);
  const root = fs.mkdtempSync(path.join(require('os').tmpdir(), 'vc-names-'));
  try {
    assert.equal(resolveConfigPath(root, {}, ['node', 'v', 'x.yml']), path.resolve('x.yml'));
    assert.equal(resolveConfigPath(root, { DIELCLOUD_CONFIG: 'a.yml', AEON_YML: 'b.yml' }, []), path.join(root, 'a.yml'));
    assert.equal(resolveConfigPath(root, { AEON_YML_PATH: 'c.yml' }, []), path.join(root, 'c.yml'));
    assert.equal(resolveConfigPath(root, {}, []), path.join(root, next));
    fs.writeFileSync(path.join(root, next), 'skills:\n');
    fs.writeFileSync(path.join(root, legacy), 'skills:\n');
    assert.equal(resolveConfigPath(root, {}, []), path.join(root, legacy));
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('skillExists: old key resolves through the alias map both ways', () => {
  const dir = fs.mkdtempSync(path.join(require('os').tmpdir(), 'vc-skills-'));
  try {
    const mk = (n) => { fs.mkdirSync(path.join(dir, n)); fs.writeFileSync(path.join(dir, n, 'SKILL.md'), '# ' + n); };
    mk('renamed-new');
    mk('kept-old');
    const aliases = { 'renamed-old': 'renamed-new', 'kept-old': 'kept-new' };
    assert.equal(skillExists('renamed-old', dir, aliases), true);
    assert.equal(skillExists('kept-new', dir, aliases), true);
    assert.equal(skillExists('kept-old', dir, aliases), true);
    assert.equal(skillExists('missing', dir, aliases), false);
    assert.equal(skillExists('renamed-old', dir, {}), false);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('resolveWorkflowPath: diel-cloud.yml when present, else legacy aeon.yml', () => {
  const dir = fs.mkdtempSync(path.join(require('os').tmpdir(), 'vc-wf-'));
  try {
    assert.equal(resolveWorkflowPath(dir), path.join(dir, 'aeon.yml'));
    fs.writeFileSync(path.join(dir, 'aeon.yml'), 'name: shim\n');
    fs.writeFileSync(path.join(dir, 'diel-cloud.yml'), 'name: runner\n');
    assert.equal(resolveWorkflowPath(dir), path.join(dir, 'diel-cloud.yml'));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

// --- check 8: SKILL.md frontmatter hooks (ADR-0001, #111) --------------------

test('readSkillHooks: block list, inline list, legacy top-level and CRLF all parse', () => {
  assert.deepEqual(readSkillHooks('---\nmetadata:\n  pre:\n    - scripts/a.sh\n    - scripts/b.sh\n---\n').pre, ['scripts/a.sh', 'scripts/b.sh']);
  assert.deepEqual(readSkillHooks('---\nmetadata:\n  pre: [scripts/a.sh, scripts/b.sh]\n---\n').pre, ['scripts/a.sh', 'scripts/b.sh']);
  assert.deepEqual(readSkillHooks('---\npre:\n  - scripts/a.sh\n---\n').pre, ['scripts/a.sh']);
  assert.deepEqual(readSkillHooks('---\r\nmetadata:\r\n  pre:\r\n    - scripts/a.sh\r\n---\r\n').pre, ['scripts/a.sh']);
  assert.deepEqual(readSkillHooks('---\nmetadata:\n  pre: []\n---\n').pre, []);
});

test('readSkillHooks: an inline comment and surrounding quotes are stripped from a hook', () => {
  const h = readSkillHooks('---\nmetadata:\n  pre:\n    - scripts/a.sh  # needs forge\n    - "scripts/b.sh"\n---\n');
  assert.deepEqual(h.pre, ['scripts/a.sh', 'scripts/b.sh']);
});

test('readSkillHooks: pre and post are read independently', () => {
  const h = readSkillHooks('---\nmetadata:\n  pre:\n    - scripts/a.sh\n  post:\n    - scripts/z.sh\n---\n');
  assert.deepEqual(h.pre, ['scripts/a.sh']);
  assert.deepEqual(h.post, ['scripts/z.sh']);
});

test('readSkillHooks: a cache map reads scalar, block and inline paths, and closes on a sibling key', () => {
  const scalar = readSkillHooks('---\nmetadata:\n  cache:\n    paths: ~/.foundry\n    salt: v2\n    key-file: x/package-lock.json\n    restore-keys: "true"\n---\n');
  assert.deepEqual(scalar.cache.paths, ['~/.foundry']);
  assert.equal(scalar.cache.salt, 'v2');
  assert.equal(scalar.cache.keyFile, 'x/package-lock.json');
  assert.equal(scalar.cache.restoreKeys, 'true');
  const block = readSkillHooks('---\nmetadata:\n  cache:\n    paths:\n      - ~/a\n      - ~/b\n---\n');
  assert.deepEqual(block.cache.paths, ['~/a', '~/b']);
  // The mode: line is a sibling of cache:, so it must not be read as one more
  // cache attribute and the map must not swallow what follows it.
  const sibling = readSkillHooks('---\nmetadata:\n  cache:\n    paths: ~/a\n  mode: read-only\n  pre:\n    - scripts/a.sh\n---\n');
  assert.deepEqual(sibling.cache.paths, ['~/a']);
  assert.equal(sibling.cache.salt, '');
  assert.deepEqual(sibling.pre, ['scripts/a.sh']);
});

test('readSkillHooks: a scalar pre: is an error, not a one-item list', () => {
  const h = readSkillHooks('---\nmetadata:\n  pre: scripts/a.sh\n---\n');
  assert.deepEqual(h.pre, []);
  assert.match(h.errors[0], /must be a list/);
});

test('readSkillHooks: an unknown cache attribute is reported, not dropped', () => {
  const h = readSkillHooks('---\nmetadata:\n  cache:\n    paths: ~/a\n    max-size: 1GB\n---\n');
  assert.match(h.errors.join(' '), /unknown metadata.cache key: max-size/);
});

test('readSkillHooks: nothing outside the frontmatter block is read', () => {
  const h = readSkillHooks('---\nname: x\n---\n\nSome prose:\n\npre:\n  - scripts/evil.sh\n');
  assert.deepEqual(h.pre, []);
});

// The three below are what a real parser buys and the two line readers could not
// express (#133). A duplicated key used to resolve silently to whichever block the
// scanner happened to reach last; a tag used to read as an ordinary scalar.
test('readSkillHooks: a duplicated cache: block is a finding, not a silent last-wins', () => {
  const h = readSkillHooks('---\nmetadata:\n  cache:\n    paths: ~/a\n  cache:\n    paths: ~/b\n---\n');
  assert.match(h.errors.join(' '), /duplicate frontmatter key/);
  assert.deepEqual(h.cache.paths, []);
});

test('readSkillHooks: malformed YAML fails the gate instead of reading as no hooks', () => {
  const h = readSkillHooks('---\nmetadata:\n  pre:\n - a\n  - b\n---\n');
  assert.match(h.errors.join(' '), /not valid YAML/);
});

test('readSkillHooks: a YAML tag is refused rather than constructed', () => {
  const h = readSkillHooks("---\nmetadata:\n  pre: !!python/object/apply:os.system ['true']\n---\n");
  assert.deepEqual(h.pre, []);
  assert.ok(h.errors.length > 0);
});

test('readSkillHooksBatch: one call answers every file, and a bad one carries its own error', () => {
  const root = hookTree({ one: 'metadata:\n  pre:\n    - scripts/ok.sh', two: 'category: dev' });
  try {
    const files = ['one', 'two'].map((n) => path.join(root, 'skills', n, 'SKILL.md'));
    const batch = readSkillHooksBatch(files.concat([path.join(root, 'skills', 'gone', 'SKILL.md')]));
    assert.equal(batch.problem, undefined);
    assert.deepEqual(batch.records[0].pre, ['scripts/ok.sh']);
    assert.deepEqual(batch.records[1].pre, []);
    assert.match(batch.records[2].errors.join(' '), /cannot read /);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('analyzeSkillHooks: a repo-owned hook whose script exists passes', () => {
  const root = hookTree({ good: 'metadata:\n  pre:\n    - scripts/ok.sh\n  post:\n    - scripts/ok.sh' });
  try {
    fs.writeFileSync(path.join(root, 'scripts', 'ok.sh'), '#!/usr/bin/env bash\nexit 0\n');
    const r = analyzeSkillHooks(path.join(root, 'skills'), root, null);
    assert.deepEqual(r.problems, []);
    assert.equal(r.declared, 1);
    assert.equal(r.checked, 2);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('analyzeSkillHooks: a missing script, inline shell, traversal and an expression each fail', () => {
  const cases = [
    ['metadata:\n  pre:\n    - scripts/gone.sh', /missing from the checkout/],
    ['metadata:\n  pre:\n    - echo hi', /no inline shell/],
    ['metadata:\n  pre:\n    - scripts/../../etc/x.sh', /cannot traverse/],
    ['metadata:\n  pre:\n    - scripts/${{ runner.os }}.sh', /cannot carry a GitHub expression/],
    ['metadata:\n  pre:\n    - https://evil.example/x.sh', /no remote URL/],
    ['metadata:\n  pre: scripts/ok.sh', /must be a list/],
  ];
  for (const [body, want] of cases) {
    const root = hookTree({ bad: body });
    try {
      fs.writeFileSync(path.join(root, 'scripts', 'ok.sh'), '#!/usr/bin/env bash\nexit 0\n');
      const r = analyzeSkillHooks(path.join(root, 'skills'), root, null);
      assert.equal(r.problems.length, 1, `expected one problem for: ${body}`);
      assert.match(r.problems[0], want);
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  }
});

test('analyzeSkillHooks: a pack-declared hook fails, and an unreadable skills.lock fails closed', () => {
  const lock = '[{"skill_name":"packed","source_repo":"someone/else"}]';
  const root = hookTree({ packed: 'metadata:\n  pre:\n    - scripts/ok.sh' }, lock);
  try {
    fs.writeFileSync(path.join(root, 'scripts', 'ok.sh'), '#!/usr/bin/env bash\nexit 0\n');
    const r = analyzeSkillHooks(path.join(root, 'skills'), root, skillLockNames(root));
    assert.equal(r.problems.length, 1);
    assert.match(r.problems[0], /repo-owned skills only/);
    // A pack skill that declares nothing must not trip the gate at all: the
    // generic step runs for every skill, so a false positive fails every run.
    const quiet = hookTree({ packed: 'category: dev' }, lock);
    try {
      assert.equal(analyzeSkillHooks(path.join(quiet, 'skills'), quiet, skillLockNames(quiet)).problems.length, 0);
    } finally {
      fs.rmSync(quiet, { recursive: true, force: true });
    }
    const broken = hookTree({ any: 'metadata:\n  pre:\n    - scripts/ok.sh' }, 'not json');
    try {
      assert.match(analyzeSkillHooks(path.join(broken, 'skills'), broken, skillLockNames(broken)).problems[0], /not valid JSON/);
    } finally {
      fs.rmSync(broken, { recursive: true, force: true });
    }
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('analyzeSkillHooks: cache attributes with no paths, and a bad key-file, each fail', () => {
  const root = hookTree({
    noPaths: 'metadata:\n  cache:\n    salt: v1',
    badKey: 'metadata:\n  cache:\n    paths: ~/a\n    key-file: ../outside.lock',
    missingKey: 'metadata:\n  cache:\n    paths: ~/a\n    key-file: nope/package-lock.json',
  });
  try {
    const r = analyzeSkillHooks(path.join(root, 'skills'), root, null);
    assert.equal(r.problems.length, 3);
    assert.match(r.problems.join('\n'), /no cache paths/);
    assert.match(r.problems.join('\n'), /plain repo-relative path/);
    assert.match(r.problems.join('\n'), /key-file is missing/);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('analyzeSkillHooks: a bundled copy with no skills directory reports itself instead of failing', () => {
  const missing = path.join(require('os').tmpdir(), 'vc-definitely-not-here');
  assert.equal(analyzeSkillHooks(path.join(missing, 'skills'), missing, null), null);
});

test('the shipped repo declares the #112 hooks and invariant 8 accepts every one', () => {
  const r = analyzeSkillHooks();
  assert.notEqual(r, null);
  // #112 extracted the 15 conditional steps into declarations, so this repo is no
  // longer the inert case. Both counts are asserted rather than "non-zero": a
  // ninth skill, or a hook path added or dropped, is a deliberate edit here, in
  // step with the parity table in scripts/tests/test_skill_hook_scripts.sh.
  assert.equal(r.declared, 8);
  assert.equal(r.checked, 12);
  assert.deepEqual(r.problems, []);
});

test('a step conditioned on a skill name is reported, != and other outputs are not', () => {
  const wf = [
    'jobs:', '  run:', '    steps:',
    '      - name: Per skill', "        if: steps.work.outputs.mode != '' && steps.skill.outputs.name == 'x'",
    '      - name: Legacy alias', "        if: 'y' == steps.skilldir.outputs.legacy",
    '      - name: Excluded', "        if: steps.skill.outputs.name != 'create-prove'",
    '      - name: Generic', "        if: steps.work.outputs.mode != ''",
  ].join('\n');
  assert.deepStrictEqual(skillConditionedSteps(wf).map((s) => s.name), ['Per skill', 'Legacy alias']);
});
