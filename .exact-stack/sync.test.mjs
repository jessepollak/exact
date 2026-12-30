import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  buildIssueDiff,
  formatPruneReport,
  formatStatus,
  formatSyncResult,
  getPruneReport,
  getStatus,
  loadManifest,
  parseArgs,
  runGit,
  syncStack,
  validateManifest,
} from './sync.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));

function makeTempRepo() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-test-'));
  runGit(['init', '-b', 'main'], { cwd: dir });
  runGit(['config', 'user.email', 'test-runner@example.invalid'], { cwd: dir });
  runGit(['config', 'user.name', 'Test'], { cwd: dir });
  return dir;
}

function commitFile(dir, relPath, content, message) {
  const full = path.join(dir, relPath);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  fs.writeFileSync(full, content, 'utf8');
  runGit(['add', relPath], { cwd: dir });
  runGit(['commit', '-m', message], { cwd: dir });
  return runGit(['rev-parse', 'HEAD'], { cwd: dir }).stdout.trim();
}

function writeManifest(dir, manifest) {
  const p = path.join(dir, '.exact-stack', 'manifest.json');
  fs.mkdirSync(path.dirname(p), { recursive: true });
  fs.writeFileSync(p, JSON.stringify(manifest, null, 2) + '\n', 'utf8');
  return p;
}

function worktreeCount(dir) {
  return runGit(['worktree', 'list', '--porcelain'], { cwd: dir })
    .stdout.split('\n').filter((l) => l.startsWith('worktree ')).length;
}

test('live manifest parses and validates with 29 patches and 54 commits from roots/main-ab16457ea9', () => {
  const manifest = loadManifest(path.join(HERE, 'manifest.json'));
  assert.equal(manifest.version, 1);
  assert.equal(manifest.upstreamRepo, 'expo/exact');
  assert.equal(manifest.patches.length, 29);
  const commitTotal = manifest.patches.reduce((n, p) => n + p.commits.length, 0);
  assert.equal(commitTotal, 54);
  const pan = manifest.patches.find((p) => p.issue === 8309);
  assert.ok(pan.commits.some((c) => c.startsWith('cb63dfc473')));
  assert.ok(manifest.patches.some((p) => p.commits.some((c) => c.startsWith('9037ded9a2'))));
  const clip = manifest.patches.find((p) => p.id === 'macos-outline-none-field-clip');
  assert.deepEqual(clip.commits.map((c) => c.slice(0, 10)), ['8fef8c73e0', '9e1f5074f1', 'a348eae1fc']);
  const blank = manifest.patches.find((p) => p.id === 'macos-blank-press-field-release');
  assert.deepEqual(blank.commits.map((c) => c.slice(0, 10)), ['0779046b57', 'ebfd328c35', '5d885c8a01']);
  const baseline = manifest.patches.find((p) => p.id === 'macos-coretext-baseline-smoothing');
  assert.deepEqual(baseline.commits.map((c) => c.slice(0, 10)), ['8d2400e137']);
  const nestedText = manifest.patches.find((p) => p.id === 'dynamic-nested-text-selection');
  assert.deepEqual(nestedText.commits.map((c) => c.slice(0, 10)), ['8153a78aa8']);
  const showBack = manifest.patches.find((p) => p.id === 'macos-withheld-toolbar-showback-fix');
  assert.deepEqual(showBack.commits.map((c) => c.slice(0, 10)), ['57e64076e3']);
  const pills = manifest.patches.find((p) => p.id === 'inline-pill-geometry-and-mac-tooltips');
  assert.deepEqual(pills.commits.map((c) => c.slice(0, 10)), ['d9e7614419']);
  const ctrl = manifest.patches.find((p) => p.id === 'macos-control-socket-offscreen-capture');
  assert.deepEqual(ctrl.commits.map((c) => c.slice(0, 10)), ['a51d62da69', '2c00ba4735', '27db4745fb']);
  const keyboard = manifest.patches.find((p) => p.id === 'ios-pages-move-with-keyboard');
  assert.deepEqual(keyboard.commits.map((c) => c.slice(0, 10)), ['e7ee6b3a96']);
  const tabs = manifest.patches.find((p) => p.id === 'ios-filling-tab-bar-behind-keyboard');
  assert.deepEqual(tabs.commits.map((c) => c.slice(0, 10)), ['e775490f0f']);
  const riding = manifest.patches.find((p) => p.id === 'ios-still-tabs-and-riding-composer');
  assert.deepEqual(riding.commits.map((c) => c.slice(0, 10)), ['1768c5327e']);
  const tabMenu = manifest.patches.find((p) => p.id === 'ios-native-tab-menu');
  assert.deepEqual(tabMenu.commits.map((c) => c.slice(0, 10)), ['baa3d381c0']);
  const cycleGuards = manifest.patches.find((p) => p.id === 'ios-view-layer-cycle-guards');
  assert.deepEqual(cycleGuards.commits.map((c) => c.slice(0, 10)), ['c315641448']);
  const reused = manifest.patches.find((p) => p.id === 'reused-box-cycles');
  assert.deepEqual(reused.commits.map((c) => c.slice(0, 10)), ['f96a80c424']);
  const caret = manifest.patches.find((p) => p.id === 'ios-growing-caret');
  assert.deepEqual(caret.commits.map((c) => c.slice(0, 10)), ['1b3fde4162']);
  const coldBoot = manifest.patches.find((p) => p.id === 'ios-cold-boot-fast-path');
  assert.equal(coldBoot.issue, 16695);
  assert.deepEqual(coldBoot.commits.map((c) => c.slice(0, 10)), ['e4db2ca2de', '15da75a768', '3d23ad1ab3']);
  const tailAppend = manifest.patches.find((p) => p.id === 'windowed-tail-append');
  assert.deepEqual(tailAppend.commits.map((c) => c.slice(0, 10)), ['c9ca319b87', '9c4b065946', '98cd8447c5']);
  const decorations = manifest.patches.find((p) => p.id === 'textarea-decorations');
  assert.deepEqual(decorations.commits.map((c) => c.slice(0, 10)), ['de3e646681', '3363ed27b9', '48802ed5b5', '2f41aab84b']);
  const mounted = manifest.patches.find((p) => p.id === 'mounted-text-index');
  assert.deepEqual(mounted.commits.map((c) => c.slice(0, 10)), ['a06284c48f']);
  const pooled = manifest.patches.find((p) => p.id === 'ios-pooled-control-scheme');
  assert.deepEqual(pooled.commits.map((c) => c.slice(0, 10)), ['d9336e8d23']);
  const chips = manifest.patches.find((p) => p.id === 'inline-chip-adornments-and-hover-fragments');
  assert.deepEqual(chips.commits, [
    "05a9d7bceda97ed924302ca25fe1c443f9fab5ae",
    "d709cf899df517be3f14f3afe86620ebc4b4aa46",
    "fb09cf7105194cf2a3a01051a22dda776bf43163",
    "d74582a06b1a98a75c0206a3134e9425f480a100",
    "24fffea5f7ee3bc3e8ced0c017e850de3690553d",
    "4ff8f96269dce3f1bc1fd1b849b8f6c89a0b1584",
    "c28848d5bdca860204e58d89cd1c1bb52e55a82c",
    "81ce121299481cc561b8cb548829e31688df6793",
    "7b296f46116abc7cb2b54fa0d5f7bed1594f83f4",
    "a769b30668c066bbd966d9a394e19b85daf687b4",
  ]);
  for (const p of manifest.patches) {
    assert.equal(p.verify, null);
  }
});

test('manifest validation rejects unreadable, truncated, malformed, and non-hash commit ranges', () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-manifest-'));
  try {
    assert.throws(() => loadManifest(path.join(tmp, 'missing.json')), /Failed to read manifest/);
    const broken = path.join(tmp, 'broken.json');
    fs.writeFileSync(broken, '{"version": 1', 'utf8');
    assert.throws(() => loadManifest(broken), /Invalid JSON/);
    assert.throws(() => validateManifest([]), /JSON object/);
    assert.throws(() => validateManifest({ version: 2, upstreamRepo: 'a/b', base: 'abc1234', patches: [] }), /version/);
    assert.throws(() => validateManifest({ version: 1, upstreamRepo: 'bad', base: 'abc1234', patches: [] }), /upstreamRepo/);
    assert.throws(() => validateManifest({
      version: 1, upstreamRepo: 'expo/exact', base: 'abc1234',
      patches: [
        { id: 'dup', title: 'A', issue: 1, commits: ['aaaaaaa'] },
        { id: 'dup', title: 'B', issue: 2, commits: ['bbbbbbb'] },
      ],
    }), /Duplicate patch id/);
    assert.throws(() => validateManifest({
      version: 1, upstreamRepo: 'expo/exact', base: 'abc1234',
      patches: [{ id: 'x', title: 'A', issue: -1, commits: ['aaaaaaa'] }],
    }), /positive integer/);
    assert.throws(() => validateManifest({
      version: 1, upstreamRepo: 'expo/exact', base: 'abc1234',
      patches: [{ id: 'x', title: 'A', issue: null, commits: [] }],
    }), /non-empty array/);
    for (const badHash of ['aaaaaaa..bbbbbbb', 'HEAD', '--abort', 'abc123', 'zzzzzzz', 'abc1234^']) {
      assert.throws(() => validateManifest({
        version: 1, upstreamRepo: 'expo/exact', base: 'abc1234',
        patches: [{ id: 'x', title: 'A', issue: null, commits: [badHash] }],
      }), /invalid commit hash/);
    }
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('parseArgs handles flags and rejects unknown or incomplete arguments', () => {
  const parsed = parseArgs(['--sync', '--base', 'main', '--dry-run', '--run-tests', '--write-pin', 'out.json', '--update-ref', 'refs/heads/x']);
  assert.equal(parsed.mode, 'sync');
  assert.equal(parsed.base, 'main');
  assert.equal(parsed.dryRun, true);
  assert.equal(parsed.runTests, true);
  assert.equal(parsed.writePin, 'out.json');
  assert.equal(parsed.updateRef, 'refs/heads/x');
  assert.throws(() => parseArgs(['--bogus']), /Unknown argument/);
  assert.throws(() => parseArgs(['--write-pin']), /Missing value/);
  assert.throws(() => parseArgs(['--issue-diff', '--dry-run']), /Missing value/);
});

test('verified mode (--run-tests) requires discriminating verifier: fails on manifest.base and passes on --base', () => {
  const repo = makeTempRepo();
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base commit');
    runGit(['checkout', '-b', 'stack'], { cwd: repo });
    const cDiscrim = commitFile(repo, 'closed-pass.txt', 'fixed\n', 'Fix closed-pass bug');
    const cNonDiscrim = commitFile(repo, 'non-discrim.txt', 'still-needed\n', 'Non-discrim patch');
    const cNoVerify = commitFile(repo, 'no-verify.txt', 'manual\n', 'Closed without verifier');
    const cFailing = commitFile(repo, 'closed-fail.txt', 'still-broken\n', 'Fix closed-fail bug');
    const cOpen = commitFile(repo, 'open.txt', 'open-patch\n', 'Keep open patch');

    runGit(['checkout', 'main'], { cwd: repo });
    const upstreamSha = commitFile(repo, 'upstream-fixed.txt', 'landed\n', 'Upstream landed fix');

    const manifestPath = writeManifest(repo, {
      version: 1,
      upstreamRepo: 'expo/exact',
      base: baseSha,
      stackRef: 'stack',
      patches: [
        { id: 'closed-discrim', title: 'Discriminating', issue: 101, commits: [cDiscrim], verify: 'check-upstream-fixed' },
        { id: 'closed-nondiscrim', title: 'Non-discriminating', issue: 102, commits: [cNonDiscrim], verify: 'check-base-exists' },
        { id: 'closed-noverify', title: 'No verifier', issue: 103, commits: [cNoVerify], verify: null },
        { id: 'closed-fail', title: 'Closed fail', issue: 104, commits: [cFailing], verify: 'check-still-broken' },
        { id: 'open-patch', title: 'Open patch', issue: 105, commits: [cOpen], verify: null },
      ],
    });

    const states = { 101: 'CLOSED', 102: 'CLOSED', 103: 'CLOSED', 104: 'CLOSED', 105: 'OPEN' };
    const lookup = (_repo, n) => ({ number: n, state: states[n], title: 'Issue ' + n, url: '' });

    const runner = (cmd, cwd) => {
      const head = runGit(['rev-parse', 'HEAD'], { cwd }).stdout.trim();
      if (cmd === 'check-upstream-fixed') {
        return head === upstreamSha ? { ok: true, code: 0, output: 'fixed' } : { ok: false, code: 1, output: 'missing on base' };
      }
      if (cmd === 'check-base-exists') {
        // Passes on BOTH unpatched base and target -> non-discriminating!
        return { ok: true, code: 0, output: 'always passes' };
      }
      return { ok: false, code: 1, output: 'still failing' };
    };

    const res = syncStack({
      repoRoot: repo, manifestPath, base: 'main', dryRun: true, runTests: true,
      issueLookup: lookup, testRunner: runner,
    });

    assert.equal(res.ok, true);
    assert.deepEqual(res.dropped.map((d) => [d.id, d.reason]), [['closed-discrim', 'closed-verified']]);
    assert.deepEqual(res.retainedClosedFailing.map((r) => r.id), ['closed-fail']);
    assert.deepEqual(
      res.retainedClosedUnverified.map((r) => [r.id, r.reason]),
      [['closed-nondiscrim', 'non-discriminating'], ['closed-noverify', 'no-verifier']]
    );
    assert.deepEqual(
      res.applied.map((a) => a.patchId),
      ['closed-nondiscrim', 'closed-noverify', 'closed-fail', 'open-patch']
    );
    const formatted = formatSyncResult(res);
    assert.match(formatted, /closed-verified/);
    assert.match(formatted, /closed-but-failing/);
    assert.match(formatted, /closed-unverified/);
    assert.equal(worktreeCount(repo), 1);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('--update-ref refuses protected refs, checked-out worktree refs, and concurrent ref changes (CAS)', () => {
  const repo = makeTempRepo();
  const extraWt = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-checkedout-'));
  const checkedOutDir = path.join(extraWt, 'wt');
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    runGit(['checkout', '-b', 'stack'], { cwd: repo });
    const c1 = commitFile(repo, 'feat.txt', 'feat\n', 'Feature');
    runGit(['checkout', 'main'], { cwd: repo });
    const mainSha = commitFile(repo, 'up.txt', 'up\n', 'Upstream');
    runGit(['branch', 'roots/live', mainSha], { cwd: repo });
    runGit(['worktree', 'add', checkedOutDir, 'roots/live'], { cwd: repo });
    runGit(['branch', 'roots/raced', mainSha], { cwd: repo });

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha,
      patches: [{ id: 'p1', title: 'P1', issue: 1, commits: [c1], verify: null }],
    });
    const lookup = () => ({ number: 1, state: 'OPEN' });

    assert.throws(() => syncStack({
      repoRoot: repo, manifestPath, base: 'main', updateRef: 'refs/heads/main', issueLookup: lookup,
    }), /protected ref/);
    assert.throws(() => syncStack({
      repoRoot: repo, manifestPath, base: 'main', updateRef: 'refs/heads/master', issueLookup: lookup,
    }), /protected ref/);
    assert.throws(() => syncStack({
      repoRoot: repo, manifestPath, base: 'main', updateRef: 'refs/heads/roots/live', issueLookup: lookup,
    }), /checked-out ref/);

    // Simulate concurrent move of roots/raced during replay; CAS must fail and leave raced ref intact.
    const pinOut = path.join(repo, 'raced-pin.json');
    assert.throws(() => syncStack({
      repoRoot: repo, manifestPath, base: 'main', updateRef: 'refs/heads/roots/raced', writePin: pinOut,
      issueLookup: lookup,
      _beforePublish: () => {
        runGit(['update-ref', 'refs/heads/roots/raced', baseSha], { cwd: repo });
      },
    }));
    assert.equal(runGit(['rev-parse', 'refs/heads/roots/raced'], { cwd: repo }).stdout.trim(), baseSha);
    assert.equal(fs.existsSync(pinOut), false);
    assert.equal(worktreeCount(repo), 2);
  } finally {
    runGit(['worktree', 'remove', '--force', checkedOutDir], { cwd: repo, allowFailure: true });
    fs.rmSync(extraWt, { recursive: true, force: true });
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('combined --update-ref + --write-pin fails atomically if pin target is a directory', () => {
  const repo = makeTempRepo();
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    runGit(['checkout', '-b', 'stack'], { cwd: repo });
    const c1 = commitFile(repo, 'feat.txt', 'feat\n', 'Feature');
    runGit(['checkout', 'main'], { cwd: repo });
    const mainSha = commitFile(repo, 'up.txt', 'up\n', 'Upstream');
    runGit(['branch', 'publish', mainSha], { cwd: repo });
    const dirTarget = path.join(repo, 'pin-is-dir');
    fs.mkdirSync(dirTarget);

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha,
      patches: [{ id: 'p1', title: 'P1', issue: 1, commits: [c1], verify: null }],
    });

    assert.throws(() => syncStack({
      repoRoot: repo, manifestPath, base: 'main',
      updateRef: 'refs/heads/publish', writePin: dirTarget,
      issueLookup: () => ({ number: 1, state: 'OPEN' }),
    }), /directory/);
    assert.equal(runGit(['rev-parse', 'refs/heads/publish'], { cwd: repo }).stdout.trim(), mainSha);
    assert.equal(worktreeCount(repo), 1);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('sync never prunes unrelated missing/offline registered worktrees', () => {
  const repo = makeTempRepo();
  const holder = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-offline-'));
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    const offlineOrig = path.join(holder, 'old-location');
    const offlineMoved = path.join(holder, 'moved-location');
    runGit(['worktree', 'add', '--detach', offlineOrig, baseSha], { cwd: repo });
    fs.renameSync(offlineOrig, offlineMoved);
    runGit(['config', 'gc.worktreePruneExpire', 'now'], { cwd: repo });
    const gitdirMeta = path.join(repo, '.git', 'worktrees', 'old-location', 'gitdir');
    fs.utimesSync(gitdirMeta, new Date('2020-01-01T00:00:00Z'), new Date('2020-01-01T00:00:00Z'));

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha, patches: [],
    });
    const res = syncStack({ repoRoot: repo, manifestPath, base: 'main', dryRun: true, issueLookup: () => ({ state: 'OPEN' }) });
    assert.equal(res.ok, true);
    const porcelain = runGit(['worktree', 'list', '--porcelain'], { cwd: repo }).stdout;
    assert.ok(porcelain.includes(offlineOrig), 'unrelated offline worktree registration must remain intact');
  } finally {
    fs.rmSync(holder, { recursive: true, force: true });
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('clean replay updates unchecked-out ref, writes exact-pin.json schema, skips already-upstream commits', () => {
  const repo = makeTempRepo();
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    runGit(['checkout', '-b', 'stack'], { cwd: repo });
    const cAlready = commitFile(repo, 'same.txt', 'already-landed\n', 'Already landed upstream');
    const cOpen = commitFile(repo, 'feature.txt', 'feat\n', 'Feature patch');
    const cUnfiled = commitFile(repo, 'local.txt', 'local\n', 'Local tweak');

    runGit(['checkout', 'main'], { cwd: repo });
    commitFile(repo, 'same.txt', 'already-landed\n', 'Upstream landed same change');
    const mainTip = runGit(['rev-parse', 'HEAD'], { cwd: repo }).stdout.trim();

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha, stackRef: 'stack',
      patches: [
        { id: 'already', title: 'Already', issue: 201, commits: [cAlready], verify: null },
        { id: 'feat', title: 'Feature', issue: 202, commits: [cOpen], verify: null },
        { id: 'local', title: 'Local', issue: null, commits: [cUnfiled], verify: null },
      ],
    });

    const lookup = (_repo, n) => ({ number: n, state: 'OPEN', title: 'Issue ' + n, url: '' });
    const pinOut = path.join(repo, 'tmp-out', 'exact-pin.json');

    const dry = syncStack({
      repoRoot: repo, manifestPath, base: 'main', dryRun: true,
      writePin: pinOut, updateRef: 'refs/heads/roots/current', issueLookup: lookup,
    });
    assert.equal(dry.ok, true);
    assert.equal(fs.existsSync(pinOut), false);
    assert.equal(runGit(['show-ref', '--verify', 'refs/heads/roots/current'], { cwd: repo, allowFailure: true }).ok, false);

    const applied = syncStack({
      repoRoot: repo, manifestPath, base: 'main', dryRun: false,
      writePin: pinOut, updateRef: 'refs/heads/roots/current', issueLookup: lookup,
    });
    assert.equal(applied.ok, true);
    assert.equal(applied.skippedEmpty.length, 1);
    assert.equal(runGit(['rev-parse', 'HEAD'], { cwd: repo }).stdout.trim(), mainTip);
    assert.equal(runGit(['rev-parse', 'refs/heads/roots/current'], { cwd: repo }).stdout.trim(), applied.headSha);
    assert.equal(worktreeCount(repo), 1);

    const pin = JSON.parse(fs.readFileSync(pinOut, 'utf8'));
    assert.equal(pin.base, mainTip);
    assert.equal(pin.head, applied.headSha);
    assert.equal(pin.patches.length, 2);
    assert.deepEqual(Object.keys(pin.patches[0]).sort(), ['commit', 'subject', 'upstream']);
    assert.equal(pin.patches[0].upstream, 'https://github.com/expo/exact/issues/202');
    assert.equal(pin.patches[1].upstream, 'not filed yet');

    const status = getStatus({ repoRoot: repo, manifestPath, base: 'main', issueLookup: lookup });
    assert.equal(status.behindCount, 1);
    assert.match(formatStatus(status), /\[OPEN\s*\] #202/);
    assert.match(formatStatus(status), /\[unfiled\] unfiled/);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('conflict detection reports exact patch/commit/files and cleans up temp worktree', () => {
  const repo = makeTempRepo();
  try {
    const baseSha = commitFile(repo, 'shared.txt', 'line1\n', 'base');
    runGit(['checkout', '-b', 'stack'], { cwd: repo });
    const cClean = commitFile(repo, 'other.txt', 'ok\n', 'Clean patch');
    const cConflict = commitFile(repo, 'shared.txt', 'patch-version\n', 'Conflicting patch');

    runGit(['checkout', 'main'], { cwd: repo });
    commitFile(repo, 'shared.txt', 'upstream-version\n', 'Upstream conflicting edit');

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha,
      patches: [
        { id: 'clean-first', title: 'Clean first', issue: 301, commits: [cClean], verify: null },
        { id: 'boom-patch', title: 'Boom', issue: 302, commits: [cConflict], verify: null },
      ],
    });

    const pinOut = path.join(repo, 'should-not-exist.json');
    const res = syncStack({
      repoRoot: repo, manifestPath, base: 'main', dryRun: false,
      writePin: pinOut, updateRef: 'refs/heads/roots/broken',
      issueLookup: (_r, n) => ({ number: n, state: 'OPEN' }),
    });

    assert.equal(res.ok, false);
    assert.equal(res.conflict.patchId, 'boom-patch');
    assert.equal(res.conflict.issue, 302);
    assert.equal(res.conflict.commit, cConflict);
    assert.deepEqual(res.conflict.files, ['shared.txt']);
    assert.equal(fs.existsSync(pinOut), false);
    assert.equal(runGit(['show-ref', '--verify', 'refs/heads/roots/broken'], { cwd: repo, allowFailure: true }).ok, false);
    assert.equal(worktreeCount(repo), 1);
    assert.match(formatSyncResult(res), /CONFLICT in patch boom-patch \(#302\)/);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('issue-diff formats Markdown summary, stat, diff snippet, and truncates long diffs', () => {
  const repo = makeTempRepo();
  try {
    const baseSha = commitFile(repo, 'a.txt', 'hello\n', 'base');
    const bigBody = Array.from({ length: 40 }, (_, i) => 'line-' + i).join('\n') + '\n';
    const c1 = commitFile(repo, 'a.txt', bigBody, 'Add feature lines');
    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha,
      patches: [{ id: 'my-patch', title: 'My Patch', issue: 8825, commits: [c1], verify: null, note: 'Short note' }],
    });

    const md = buildIssueDiff({ repoRoot: repo, manifestPath, patchId: 'my-patch', maxDiffLines: 10 });
    assert.match(md, /## My Patch/);
    assert.match(md, /https:\/\/github\.com\/expo\/exact\/issues\/8825/);
    assert.match(md, /Short note/);
    assert.match(md, /```diff/);
    assert.match(md, /more lines truncated/);
    assert.throws(() => buildIssueDiff({ repoRoot: repo, manifestPath, patchId: 'nope' }), /Unknown patch id/);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('prune-report uses ancestry only for prunable and isolates whitespace-colliding patch-id candidates', () => {
  const repo = makeTempRepo();
  const wtDir = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-wt-'));
  const linkedPath = path.join(wtDir, 'merged-wt');
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    runGit(['branch', 'old-merged', baseSha], { cwd: repo });

    // Advance main.
    commitFile(repo, 'main.txt', 'advance\n', 'Advance main');

    // Stack branch with string "Save as".
    runGit(['checkout', '-b', 'roots/stack', 'main'], { cwd: repo });
    const stackMid = commitFile(repo, 'ui.contract', 'text "Save as"\n', 'Copy in stack');
    runGit(['branch', 'ancestor-of-stack', stackMid], { cwd: repo });
    commitFile(repo, 'stack-only.txt', 'stack\n', 'Stack tip');

    // Distinct branch with string "Saveas" (collides under whitespace-insensitive patch-id!).
    runGit(['checkout', '-b', 'strings-in-use', 'main'], { cwd: repo });
    commitFile(repo, 'ui.contract', 'text "Saveas"\n', 'Different copy');

    // Active unmerged branch.
    runGit(['checkout', '-b', 'wip-active', 'main'], { cwd: repo });
    commitFile(repo, 'wip.txt', 'wip\n', 'Unmerged WIP');

    runGit(['checkout', 'main'], { cwd: repo });
    runGit(['worktree', 'add', '--detach', linkedPath, baseSha], { cwd: repo });

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha, stackRef: 'roots/stack', patches: [],
    });

    const rep = getPruneReport({ repoRoot: repo, manifestPath, base: 'main' });
    const byName = Object.fromEntries(rep.branches.map((b) => [b.name, b.status]));
    assert.equal(byName['main'], 'protected');
    assert.equal(byName['roots/stack'], 'protected');
    assert.equal(byName['old-merged'], 'merged-into-base');
    assert.equal(byName['ancestor-of-stack'], 'superseded-by-stack');
    assert.equal(byName['strings-in-use'], 'patch-id-candidate');
    assert.equal(byName['wip-active'], 'active');
    assert.equal(rep.worktrees.find((w) => fs.realpathSync(w.path) === fs.realpathSync(linkedPath)).status, 'merged-into-base');

    const formatted = formatPruneReport(rep);
    assert.match(formatted, /Prunable local branches \(ancestry-verified, 2 \//);
    assert.doesNotMatch(formatted, /strings-in-use.*superseded-by-stack/);
    assert.match(formatted, /Unverified patch-id branch candidates/);
    assert.equal(worktreeCount(repo), 2);
  } finally {
    runGit(['worktree', 'remove', '--force', linkedPath], { cwd: repo, allowFailure: true });
    fs.rmSync(wtDir, { recursive: true, force: true });
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('--update-ref refuses symbolic refs pointing to protected or checked-out branches', () => {
  const repo = makeTempRepo();
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    runGit(['checkout', '-b', 'stack'], { cwd: repo });
    const c1 = commitFile(repo, 'feat.txt', 'feat\n', 'Feature');
    runGit(['checkout', 'main'], { cwd: repo });
    const mainSha = commitFile(repo, 'up.txt', 'up\n', 'Upstream');
    runGit(['symbolic-ref', 'refs/heads/alias-main', 'refs/heads/main'], { cwd: repo });

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha,
      patches: [{ id: 'p1', title: 'P1', issue: 1, commits: [c1], verify: null }],
    });

    assert.throws(() => syncStack({
      repoRoot: repo, manifestPath, base: 'main', updateRef: 'refs/heads/alias-main',
      issueLookup: () => ({ number: 1, state: 'OPEN' }),
    }), /symbolic ref/);
    assert.equal(runGit(['rev-parse', 'refs/heads/main'], { cwd: repo }).stdout.trim(), mainSha);
    assert.equal(worktreeCount(repo), 1);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('failing post-checkout hook during worktree add cleans up registered temp worktree', () => {
  const repo = makeTempRepo();
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    const hookPath = path.join(repo, '.git', 'hooks', 'post-checkout');
    fs.mkdirSync(path.dirname(hookPath), { recursive: true });
    fs.writeFileSync(hookPath, '#!/bin/sh\nexit 1\n', { mode: 0o755 });

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha, patches: [],
    });

    assert.throws(() => syncStack({
      repoRoot: repo, manifestPath, base: 'main', dryRun: true,
      issueLookup: () => ({ number: 1, state: 'OPEN' }),
    }));
    assert.equal(worktreeCount(repo), 1);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('explicit verify: null skips legacy testCmd and broken negative controls (126/127/spawnError) stay closed-unverified', () => {
  const repo = makeTempRepo();
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    runGit(['checkout', '-b', 'stack'], { cwd: repo });
    const cExplicitNull = commitFile(repo, 'p1.txt', '1\n', 'Patch explicit null');
    const cExit127 = commitFile(repo, 'p2.txt', '2\n', 'Patch exit 127');
    const cExit126 = commitFile(repo, 'p3.txt', '3\n', 'Patch exit 126');
    const cSpawnErr = commitFile(repo, 'p4.txt', '4\n', 'Patch spawn err');
    runGit(['checkout', 'main'], { cwd: repo });
    const mainSha = commitFile(repo, 'up.txt', 'up\n', 'Upstream advance');

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha,
      patches: [
        { id: 'explicit-null', title: 'Explicit null', issue: 401, commits: [cExplicitNull], verify: null, testCmd: 'legacy-cmd' },
        { id: 'cmd-127', title: 'Cmd 127', issue: 402, commits: [cExit127], verify: 'cmd-127' },
        { id: 'cmd-126', title: 'Cmd 126', issue: 403, commits: [cExit126], verify: 'cmd-126' },
        { id: 'cmd-spawn', title: 'Cmd spawn', issue: 404, commits: [cSpawnErr], verify: 'cmd-spawn' },
      ],
    });

    const ranCmds = [];
    const runner = (cmd, cwd) => {
      ranCmds.push(cmd);
      const head = runGit(['rev-parse', 'HEAD'], { cwd }).stdout.trim();
      if (head === mainSha) return { ok: true, code: 0, signal: null, spawnError: false, output: 'ok' };
      if (cmd === 'cmd-127') return { ok: false, code: 127, signal: null, spawnError: false, output: 'not found' };
      if (cmd === 'cmd-126') return { ok: false, code: 126, signal: null, spawnError: false, output: 'not executable' };
      return { ok: false, code: -1, signal: null, spawnError: true, output: 'ENOENT' };
    };

    const res = syncStack({
      repoRoot: repo, manifestPath, base: 'main', dryRun: true, runTests: true,
      issueLookup: (_r, n) => ({ number: n, state: 'CLOSED' }),
      testRunner: runner,
    });

    assert.equal(res.ok, true);
    assert.equal(res.dropped.length, 0);
    assert.equal(ranCmds.includes('legacy-cmd'), false);
    assert.deepEqual(
      res.retainedClosedUnverified.map((r) => [r.id, r.reason]),
      [
        ['explicit-null', 'no-verifier'],
        ['cmd-127', 'broken-verifier'],
        ['cmd-126', 'broken-verifier'],
        ['cmd-spawn', 'broken-verifier'],
      ]
    );
    assert.equal(res.applied.length, 4);
    assert.equal(worktreeCount(repo), 1);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('prune-report separates missing/offline unmerged worktrees from ancestry-verified prunable worktrees', () => {
  const repo = makeTempRepo();
  const holder = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-missing-wt-'));
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    runGit(['checkout', '-b', 'unmerged-offline'], { cwd: repo });
    const unmergedSha = commitFile(repo, 'wip.txt', 'wip\n', 'Unmerged offline work');
    runGit(['checkout', 'main'], { cwd: repo });

    const mergedMissing = path.join(holder, 'merged-missing');
    const unmergedMissing = path.join(holder, 'unmerged-missing');
    runGit(['worktree', 'add', '--detach', mergedMissing, baseSha], { cwd: repo });
    runGit(['worktree', 'add', '--detach', unmergedMissing, unmergedSha], { cwd: repo });
    fs.rmSync(mergedMissing, { recursive: true, force: true });
    fs.rmSync(unmergedMissing, { recursive: true, force: true });

    const manifestPath = writeManifest(repo, {
      version: 1, upstreamRepo: 'expo/exact', base: baseSha, patches: [],
    });

    const rep = getPruneReport({ repoRoot: repo, manifestPath, base: 'main' });
    const wtMerged = rep.worktrees.find((w) => w.path.endsWith('merged-missing'));
    const wtUnmerged = rep.worktrees.find((w) => w.path.endsWith('unmerged-missing'));
    assert.equal(wtMerged.status, 'merged-into-base');
    assert.equal(wtMerged.missing, true);
    assert.equal(wtUnmerged.status, 'missing-unmerged');
    assert.equal(wtUnmerged.missing, true);

    const formatted = formatPruneReport(rep);
    assert.match(formatted, /Prunable worktrees \(ancestry-verified, 1 \//);
    assert.match(formatted, /Missing\/offline worktrees \(unmerged — verify before pruning, 1\):/);
    assert.match(formatted, /unmerged-missing.*\[missing-unmerged\]/);
  } finally {
    fs.rmSync(holder, { recursive: true, force: true });
    fs.rmSync(repo, { recursive: true, force: true });
  }
});
