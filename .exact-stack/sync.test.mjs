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

test('live manifest parses and validates with 10 patches and 13 commits', () => {
  const manifest = loadManifest(path.join(HERE, 'manifest.json'));
  assert.equal(manifest.version, 1);
  assert.equal(manifest.upstreamRepo, 'expo/exact');
  assert.equal(manifest.patches.length, 10);
  const commitTotal = manifest.patches.reduce((n, p) => n + p.commits.length, 0);
  assert.equal(commitTotal, 13);
});

test('manifest validation rejects unreadable, truncated, and malformed manifests', () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-manifest-'));
  try {
    assert.throws(() => loadManifest(path.join(tmp, 'missing.json')), /Failed to read manifest/);
    const broken = path.join(tmp, 'broken.json');
    fs.writeFileSync(broken, '{"version": 1', 'utf8');
    assert.throws(() => loadManifest(broken), /Invalid JSON/);
    assert.throws(() => validateManifest([]), /JSON object/);
    assert.throws(() => validateManifest({ version: 2, upstreamRepo: 'a/b', base: 'abc', patches: [] }), /version/);
    assert.throws(() => validateManifest({ version: 1, upstreamRepo: 'bad', base: 'abc', patches: [] }), /upstreamRepo/);
    assert.throws(() => validateManifest({
      version: 1, upstreamRepo: 'expo/exact', base: 'abc',
      patches: [
        { id: 'dup', title: 'A', issue: 1, commits: ['aaa'] },
        { id: 'dup', title: 'B', issue: 2, commits: ['bbb'] },
      ],
    }), /Duplicate patch id/);
    assert.throws(() => validateManifest({
      version: 1, upstreamRepo: 'expo/exact', base: 'abc',
      patches: [{ id: 'x', title: 'A', issue: -1, commits: ['aaa'] }],
    }), /positive integer/);
    assert.throws(() => validateManifest({
      version: 1, upstreamRepo: 'expo/exact', base: 'abc',
      patches: [{ id: 'x', title: 'A', issue: null, commits: [] }],
    }), /non-empty array/);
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

test('auto-drop of closed issues: verified pass drops, closed-but-failing retains', () => {
  const repo = makeTempRepo();
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base commit');
    runGit(['checkout', '-b', 'stack'], { cwd: repo });
    const cClosedPass = commitFile(repo, 'closed-pass.txt', 'fixed\n', 'Fix closed-pass bug');
    const cClosedFail = commitFile(repo, 'closed-fail.txt', 'still-needed\n', 'Fix closed-fail bug');
    const cOpen = commitFile(repo, 'open.txt', 'open-patch\n', 'Keep open patch');
    const cUnfiled = commitFile(repo, 'unfiled.txt', 'local-only\n', 'Keep unfiled patch');

    runGit(['checkout', 'main'], { cwd: repo });
    const upstreamSha = commitFile(repo, 'upstream.txt', 'new-upstream\n', 'Upstream advance');

    const manifestPath = writeManifest(repo, {
      version: 1,
      upstreamRepo: 'expo/exact',
      base: baseSha,
      stackRef: 'stack',
      patches: [
        { id: 'closed-pass', title: 'Closed pass', issue: 101, commits: [cClosedPass], testCmd: 'echo ok' },
        { id: 'closed-fail', title: 'Closed fail', issue: 102, commits: [cClosedFail], testCmd: 'exit 1' },
        { id: 'open-patch', title: 'Open patch', issue: 103, commits: [cOpen], testCmd: null },
        { id: 'unfiled-patch', title: 'Unfiled patch', issue: null, commits: [cUnfiled], testCmd: null },
      ],
    });

    const states = { 101: 'CLOSED', 102: 'CLOSED', 103: 'OPEN' };
    const lookup = (_repo, n) => ({ number: n, state: states[n], title: 'Issue ' + n, url: 'https://example.com/' + n });

    const seenCwds = [];
    const runner = (cmd, cwd) => {
      seenCwds.push(cwd);
      // Must run against clean --base before any patches are replayed.
      assert.equal(runGit(['rev-parse', 'HEAD'], { cwd }).stdout.trim(), upstreamSha);
      return cmd === 'echo ok' ? { ok: true, code: 0, output: 'ok' } : { ok: false, code: 1, output: 'assertion failed' };
    };

    const res = syncStack({
      repoRoot: repo,
      manifestPath,
      base: 'main',
      dryRun: true,
      runTests: true,
      issueLookup: lookup,
      testRunner: runner,
    });

    assert.equal(res.ok, true);
    assert.equal(seenCwds.length, 2);
    assert.deepEqual(res.dropped.map((d) => [d.id, d.reason]), [['closed-pass', 'closed-verified']]);
    assert.deepEqual(res.retainedClosedFailing.map((r) => r.id), ['closed-fail']);
    assert.deepEqual(res.applied.map((a) => a.patchId), ['closed-fail', 'open-patch', 'unfiled-patch']);
    assert.match(formatSyncResult(res), /closed-but-failing/);
    assert.equal(worktreeCount(repo), 1);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test('clean replay updates ref, writes exact-pin.json schema, skips already-upstream commits, and leaves main clean', () => {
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
      version: 1,
      upstreamRepo: 'expo/exact',
      base: baseSha,
      stackRef: 'stack',
      patches: [
        { id: 'already', title: 'Already', issue: 201, commits: [cAlready], testCmd: null },
        { id: 'feat', title: 'Feature', issue: 202, commits: [cOpen], testCmd: null },
        { id: 'local', title: 'Local', issue: null, commits: [cUnfiled], testCmd: null },
      ],
    });

    const lookup = (_repo, n) => ({ number: n, state: 'OPEN', title: 'Issue ' + n, url: '' });
    const pinOut = path.join(repo, 'tmp-out', 'exact-pin.json');

    // Dry-run must not write pin or update ref.
    const dry = syncStack({
      repoRoot: repo, manifestPath, base: 'main', dryRun: true,
      writePin: pinOut, updateRef: 'refs/heads/roots/current', issueLookup: lookup,
    });
    assert.equal(dry.ok, true);
    assert.equal(fs.existsSync(pinOut), false);
    assert.equal(runGit(['show-ref', '--verify', 'refs/heads/roots/current'], { cwd: repo, allowFailure: true }).ok, false);

    // Real apply writes pin + updates ref without dirtying main checkout.
    const applied = syncStack({
      repoRoot: repo, manifestPath, base: 'main', dryRun: false,
      writePin: pinOut, updateRef: 'refs/heads/roots/current', issueLookup: lookup,
    });
    assert.equal(applied.ok, true);
    assert.equal(applied.skippedEmpty.length, 1);
    assert.equal(applied.skippedEmpty[0].patchId, 'already');
    assert.equal(runGit(['rev-parse', 'HEAD'], { cwd: repo }).stdout.trim(), mainTip);
    assert.equal(runGit(['rev-parse', 'refs/heads/roots/current'], { cwd: repo }).stdout.trim(), applied.headSha);
    assert.equal(worktreeCount(repo), 1);

    const pin = JSON.parse(fs.readFileSync(pinOut, 'utf8'));
    assert.equal(pin.base, mainTip);
    assert.equal(pin.head, applied.headSha);
    assert.equal(pin.patches.length, 2);
    assert.deepEqual(Object.keys(pin.patches[0]).sort(), ['commit', 'subject', 'upstream']);
    assert.equal(pin.patches[0].subject, 'Feature patch');
    assert.equal(pin.patches[0].upstream, 'https://github.com/expo/exact/issues/202');
    assert.equal(pin.patches[1].upstream, 'not filed yet');
    assert.equal(pin.meta.upstreamRepo, 'expo/exact');

    // Status reports behind count and issue states.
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
      version: 1,
      upstreamRepo: 'expo/exact',
      base: baseSha,
      patches: [
        { id: 'clean-first', title: 'Clean first', issue: 301, commits: [cClean], testCmd: null },
        { id: 'boom-patch', title: 'Boom', issue: 302, commits: [cConflict], testCmd: null },
      ],
    });

    const pinOut = path.join(repo, 'should-not-exist.json');
    const res = syncStack({
      repoRoot: repo,
      manifestPath,
      base: 'main',
      dryRun: false,
      writePin: pinOut,
      updateRef: 'refs/heads/roots/broken',
      issueLookup: (_r, n) => ({ number: n, state: 'OPEN' }),
    });

    assert.equal(res.ok, false);
    assert.equal(res.conflict.patchId, 'boom-patch');
    assert.equal(res.conflict.issue, 302);
    assert.equal(res.conflict.commit, cConflict);
    assert.deepEqual(res.conflict.files, ['shared.txt']);
    assert.equal(res.applied.length, 1);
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
      version: 1,
      upstreamRepo: 'expo/exact',
      base: baseSha,
      patches: [{ id: 'my-patch', title: 'My Patch', issue: 8825, commits: [c1], testCmd: 'cargo test', note: 'Short note' }],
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

test('prune-report classifies merged, superseded-by-stack (ancestor and rebased), and active branches without deleting', () => {
  const repo = makeTempRepo();
  const wtDir = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-wt-'));
  const linkedPath = path.join(wtDir, 'merged-wt');
  try {
    const baseSha = commitFile(repo, 'base.txt', 'v1\n', 'base');
    runGit(['branch', 'old-merged', baseSha], { cwd: repo });

    // Rebased branch whose commit is cherry-picked onto stack.
    runGit(['checkout', '-b', 'rebased-side', baseSha], { cwd: repo });
    const sideCommit = commitFile(repo, 'side.txt', 'same-patch\n', 'Side patch');

    // Advance main.
    runGit(['checkout', 'main'], { cwd: repo });
    commitFile(repo, 'main.txt', 'advance\n', 'Advance main');

    // Build stack off main with cherry-picked sideCommit + extra commit.
    runGit(['checkout', '-b', 'roots/stack'], { cwd: repo });
    runGit(['cherry-pick', sideCommit], { cwd: repo });
    const stackMid = runGit(['rev-parse', 'HEAD'], { cwd: repo }).stdout.trim();
    runGit(['branch', 'ancestor-of-stack', stackMid], { cwd: repo });
    commitFile(repo, 'stack-only.txt', 'stack\n', 'Stack tip');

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
    assert.equal(byName['rebased-side'], 'superseded-by-stack');
    assert.equal(byName['wip-active'], 'active');
    assert.equal(rep.worktrees.find((w) => fs.realpathSync(w.path) === fs.realpathSync(linkedPath)).status, 'merged-into-base');
    assert.match(formatPruneReport(rep), /Prunable local branches \(3 \//);
    // Read-only guarantee: branches and worktrees still exist.
    assert.equal(worktreeCount(repo), 2);
  } finally {
    runGit(['worktree', 'remove', '--force', linkedPath], { cwd: repo, allowFailure: true });
    fs.rmSync(wtDir, { recursive: true, force: true });
    fs.rmSync(repo, { recursive: true, force: true });
  }
});
