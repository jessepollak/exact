#!/usr/bin/env node
import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const DEFAULT_MANIFEST_REL = '.exact-stack/manifest.json';
const DEFAULT_BASE = 'origin/main';
const ZERO_OID = '0000000000000000000000000000000000000000';
const COMMIT_HASH_RE = /^[0-9a-f]{7,40}$/i;
const PROTECTED_REFS = new Set(['refs/heads/main', 'refs/heads/master', 'main', 'master', 'HEAD']);

export function runGit(args, { cwd, allowFailure = false, input } = {}) {
  const res = spawnSync('git', args, { cwd, input, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  if (res.error) throw res.error;
  if (res.status !== 0 && !allowFailure) {
    const msg = (res.stderr || res.stdout || '').trim() || ('git ' + args.join(' ') + ' exited ' + res.status);
    throw new Error(msg);
  }
  return { ok: res.status === 0, code: res.status, stdout: res.stdout || '', stderr: res.stderr || '' };
}

function getVerifyCmd(patch) {
  if (Object.hasOwn(patch, 'verify')) return patch.verify ?? null;
  if (patch.testCmd !== undefined && patch.testCmd !== null) return patch.testCmd;
  return null;
}

export function validateManifest(data) {
  if (!data || typeof data !== 'object' || Array.isArray(data)) {
    throw new Error('Manifest root must be a JSON object');
  }
  if (data.version !== 1) {
    throw new Error('Unsupported manifest version: ' + String(data.version));
  }
  if (typeof data.upstreamRepo !== 'string' || !/^[^/\s]+\/[^/\s]+$/.test(data.upstreamRepo)) {
    throw new Error('Manifest upstreamRepo must be "owner/repo"');
  }
  if (typeof data.base !== 'string' || !data.base.trim() || data.base.trim().startsWith('-')) {
    throw new Error('Manifest base must be a non-empty commit or ref');
  }
  if (!Array.isArray(data.patches)) {
    throw new Error('Manifest patches must be an array');
  }
  const seenIds = new Set();
  for (let i = 0; i < data.patches.length; i++) {
    const p = data.patches[i];
    const ctx = 'patches[' + i + ']';
    if (!p || typeof p !== 'object' || Array.isArray(p)) throw new Error(ctx + ' must be an object');
    if (typeof p.id !== 'string' || !p.id.trim()) throw new Error(ctx + '.id must be a non-empty string');
    if (seenIds.has(p.id)) throw new Error('Duplicate patch id: ' + p.id);
    seenIds.add(p.id);
    if (typeof p.title !== 'string' || !p.title.trim()) throw new Error(ctx + '.title must be a non-empty string');
    if (p.issue !== null && (!Number.isInteger(p.issue) || p.issue <= 0)) {
      throw new Error(ctx + '.issue must be null or a positive integer');
    }
    if (!Array.isArray(p.commits) || p.commits.length === 0) {
      throw new Error(ctx + '.commits must be a non-empty array of commit hashes');
    }
    for (const c of p.commits) {
      if (typeof c !== 'string' || !COMMIT_HASH_RE.test(c)) {
        throw new Error(ctx + '.commits contains invalid commit hash: ' + String(c));
      }
    }
    for (const field of ['verify', 'testCmd']) {
      if (p[field] !== undefined && p[field] !== null && (typeof p[field] !== 'string' || !p[field].trim())) {
        throw new Error(ctx + '.' + field + ' must be null or a non-empty string');
      }
    }
    if (p.note !== undefined && p.note !== null && typeof p.note !== 'string') {
      throw new Error(ctx + '.note must be null or a string');
    }
  }
  return data;
}

export function loadManifest(manifestPath) {
  let raw;
  try {
    raw = fs.readFileSync(manifestPath, 'utf8');
  } catch (err) {
    throw new Error('Failed to read manifest at ' + manifestPath + ': ' + err.message);
  }
  let parsed;
  try {
    parsed = JSON.parse(raw);
  } catch (err) {
    throw new Error('Invalid JSON in manifest at ' + manifestPath + ': ' + err.message);
  }
  return validateManifest(parsed);
}

export function defaultIssueLookup(repo, issueNumber) {
  let stdout;
  try {
    stdout = execFileSync(
      'gh',
      ['issue', 'view', String(issueNumber), '-R', repo, '--json', 'number,state,title,url'],
      { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }
    );
  } catch (err) {
    const detail = (err.stderr || err.message || '').toString().trim();
    throw new Error('gh issue view #' + issueNumber + ' failed: ' + detail);
  }
  const data = JSON.parse(stdout);
  const state = typeof data.state === 'string' ? data.state.toUpperCase() : '';
  if (state !== 'OPEN' && state !== 'CLOSED') {
    throw new Error('Unexpected state for #' + issueNumber + ': ' + String(data.state));
  }
  return { number: data.number, state, title: data.title || '', url: data.url || '' };
}

function batchLookupViaGraphql(repo, issueNumbers) {
  const [owner, name] = repo.split('/');
  const fields = issueNumbers.map((n) => 'i' + n + ': issue(number: ' + n + ') { number state title url }').join(' ');
  const query = 'query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { ' + fields + ' } }';
  const stdout = execFileSync(
    'gh',
    ['api', 'graphql', '-f', 'query=' + query, '-f', 'owner=' + owner, '-f', 'name=' + name],
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }
  );
  const parsed = JSON.parse(stdout);
  const repoObj = parsed?.data?.repository;
  if (!repoObj) throw new Error('GraphQL repository lookup returned empty data');
  const out = new Map();
  for (const n of issueNumbers) {
    const item = repoObj['i' + n];
    const state = typeof item?.state === 'string' ? item.state.toUpperCase() : '';
    if (state !== 'OPEN' && state !== 'CLOSED') {
      throw new Error('Unexpected GraphQL state for #' + n + ': ' + String(item?.state));
    }
    out.set(n, { state, title: item.title || '', url: item.url || '' });
  }
  return out;
}

function defaultTestRunner(cmd, cwd) {
  const res = spawnSync('sh', ['-c', cmd], { cwd, encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 });
  if (res.error) return { ok: false, code: -1, signal: null, spawnError: true, output: res.error.message };
  return { ok: res.status === 0, code: res.status, signal: res.signal || null, spawnError: false, output: (res.stdout || '') + (res.stderr || '') };
}

function resolveIssueStates(manifest, issueLookup, { tolerateErrors = false } = {}) {
  const unique = [...new Set(manifest.patches.map((p) => p.issue).filter((n) => n !== null))];
  if (unique.length === 0) return new Map();
  if (issueLookup === defaultIssueLookup && unique.length > 1) {
    try {
      return batchLookupViaGraphql(manifest.upstreamRepo, unique);
    } catch {
      // Fall back to per-issue gh issue view so partial errors report per issue.
    }
  }
  const cache = new Map();
  for (const issueNumber of unique) {
    try {
      const info = issueLookup(manifest.upstreamRepo, issueNumber);
      const state = typeof info?.state === 'string' ? info.state.toUpperCase() : '';
      if (state !== 'OPEN' && state !== 'CLOSED') {
        throw new Error('Invalid state returned for #' + issueNumber + ': ' + String(info?.state));
      }
      cache.set(issueNumber, { state, title: info.title || '', url: info.url || '' });
    } catch (err) {
      if (!tolerateErrors) throw err;
      cache.set(issueNumber, { state: 'ERROR', error: err.message });
    }
  }
  return cache;
}

function parseWorktrees(porcelain) {
  const entries = [];
  let cur = null;
  for (const line of porcelain.split('\n')) {
    if (!line.trim()) {
      if (cur) { entries.push(cur); cur = null; }
      continue;
    }
    if (line.startsWith('worktree ')) {
      cur = { path: line.slice(9), head: null, branchRef: null, branch: null, detached: false, prunable: false };
    } else if (cur && line.startsWith('HEAD ')) {
      cur.head = line.slice(5);
    } else if (cur && line.startsWith('branch ')) {
      cur.branchRef = line.slice(7);
      cur.branch = cur.branchRef.replace(/^refs\/heads\//, '');
    } else if (cur && line === 'detached') {
      cur.detached = true;
    } else if (cur && line.startsWith('prunable')) {
      cur.prunable = true;
    }
  }
  if (cur) entries.push(cur);
  return entries;
}

function assertRefUpdatable(repoRoot, ref) {
  if (typeof ref !== 'string' || !ref.trim() || ref.startsWith('-')) {
    throw new Error('Invalid --update-ref value: ' + String(ref));
  }
  runGit(['check-ref-format', ref], { cwd: repoRoot });
  const normalized = ref.startsWith('refs/') ? ref : 'refs/heads/' + ref;
  for (const candidate of new Set([ref, normalized])) {
    const sym = runGit(['symbolic-ref', '-q', candidate], { cwd: repoRoot, allowFailure: true });
    if (sym.ok) {
      throw new Error('Refusing to update symbolic ref "' + ref + '" (-> ' + sym.stdout.trim() + ')');
    }
  }
  if (PROTECTED_REFS.has(ref) || PROTECTED_REFS.has(normalized)) {
    throw new Error('Refusing to update protected ref "' + ref + '"');
  }
  const wts = parseWorktrees(runGit(['worktree', 'list', '--porcelain'], { cwd: repoRoot }).stdout);
  for (const wt of wts) {
    if (wt.branchRef && (wt.branchRef === ref || wt.branchRef === normalized)) {
      throw new Error('Refusing to update checked-out ref "' + ref + '" (worktree: ' + wt.path + ')');
    }
  }
}

function readCurrentRefOid(repoRoot, ref) {
  const res = runGit(['show-ref', '--verify', '--hash', ref], { cwd: repoRoot, allowFailure: true });
  return res.ok ? res.stdout.trim() : ZERO_OID;
}

function assertPinTargetWritable(outPath) {
  try {
    if (fs.lstatSync(outPath).isDirectory()) {
      throw new Error('Cannot write pin file: destination "' + outPath + '" is a directory');
    }
  } catch (err) {
    if (err.code !== 'ENOENT') throw err;
  }
}

function isWorktreeRegistered(repoRoot, wtRoot, wtDir) {
  const list = runGit(['worktree', 'list', '--porcelain'], { cwd: repoRoot, allowFailure: true });
  if (!list.ok) return false;
  const targets = new Set([wtDir, path.resolve(wtDir)]);
  if (fs.existsSync(wtRoot)) {
    targets.add(path.join(fs.realpathSync(wtRoot), path.basename(wtDir)));
  }
  return parseWorktrees(list.stdout).some((wt) => targets.has(wt.path) || targets.has(path.resolve(wt.path)));
}

function removeTempWorktree(repoRoot, wtRoot, wtDir, wasAdded) {
  const errors = [];
  const registered = wasAdded || isWorktreeRegistered(repoRoot, wtRoot, wtDir);
  if (registered) {
    if (fs.existsSync(wtDir)) {
      runGit(['cherry-pick', '--abort'], { cwd: wtDir, allowFailure: true });
    }
    const rm = runGit(['worktree', 'remove', '--force', wtDir], { cwd: repoRoot, allowFailure: true });
    if (!rm.ok) {
      errors.push('git worktree remove --force ' + wtDir + ' failed: ' + (rm.stderr || rm.stdout).trim());
    }
  }
  try {
    fs.rmSync(wtRoot, { recursive: true, force: true });
  } catch (err) {
    errors.push('rmSync ' + wtRoot + ' failed: ' + err.message);
  }
  return errors;
}

export function getStatus({ repoRoot, manifestPath, base = DEFAULT_BASE, issueLookup = defaultIssueLookup }) {
  const manifest = loadManifest(manifestPath);
  const baseSha = runGit(['rev-parse', '--verify', manifest.base + '^{commit}'], { cwd: repoRoot }).stdout.trim();
  const targetSha = runGit(['rev-parse', '--verify', base + '^{commit}'], { cwd: repoRoot }).stdout.trim();
  const behindCount = Number(runGit(['rev-list', '--count', baseSha + '..' + targetSha], { cwd: repoRoot }).stdout.trim());
  const aheadCount = Number(runGit(['rev-list', '--count', targetSha + '..' + baseSha], { cwd: repoRoot }).stdout.trim());
  const states = resolveIssueStates(manifest, issueLookup, { tolerateErrors: true });
  const patches = manifest.patches.map((p) => {
    if (p.issue === null) return { ...p, issueState: 'unfiled', issueError: null };
    const info = states.get(p.issue);
    return { ...p, issueState: info.state, issueError: info.error || null };
  });
  return { manifest, baseSha, targetRef: base, targetSha, behindCount, aheadCount, patches };
}

export function formatStatus(status) {
  const lines = [
    'Exact stack status (' + status.manifest.upstreamRepo + ')',
    '  manifest base : ' + status.baseSha.slice(0, 10),
    '  target ref    : ' + status.targetRef + ' (' + status.targetSha.slice(0, 10) + ')',
    '  commits behind: ' + status.behindCount + (status.aheadCount ? ' (ahead: ' + status.aheadCount + ')' : ''),
    '',
    'Patches (' + status.patches.length + '):'
  ];
  for (const p of status.patches) {
    const issueTag = p.issue === null ? 'unfiled' : '#' + p.issue;
    const stateTag = p.issueState === 'ERROR' ? 'ERROR (' + p.issueError + ')' : p.issueState;
    lines.push(
      '  [' + stateTag.padEnd(7) + '] ' + issueTag.padEnd(8) + ' ' + p.id.padEnd(30) +
      ' (' + p.commits.length + 'c) ' + p.title
    );
  }
  return lines.join('\n');
}

export function syncStack({
  repoRoot,
  manifestPath,
  base = DEFAULT_BASE,
  dryRun = false,
  runTests = false,
  writePin = null,
  updateRef = null,
  issueLookup = defaultIssueLookup,
  testRunner = defaultTestRunner,
  _beforePublish = null,
}) {
  const manifest = loadManifest(manifestPath);
  const manifestBaseSha = runGit(['rev-parse', '--verify', manifest.base + '^{commit}'], { cwd: repoRoot }).stdout.trim();
  const baseSha = runGit(['rev-parse', '--verify', base + '^{commit}'], { cwd: repoRoot }).stdout.trim();
  let expectedOldOid = null;
  if (updateRef) {
    assertRefUpdatable(repoRoot, updateRef);
    expectedOldOid = readCurrentRefOid(repoRoot, updateRef);
  }
  const pinOutPath = writePin ? path.resolve(repoRoot, writePin) : null;
  if (pinOutPath && !dryRun) {
    assertPinTargetWritable(pinOutPath);
  }
  const states = resolveIssueStates(manifest, issueLookup, { tolerateErrors: false });

  const wtRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-sync-'));
  const wtDir = path.join(wtRoot, 'wt');
  let worktreeAdded = false;
  let unpatchedRoot = null;
  let unpatchedDir = null;
  let unpatchedAdded = false;
  let primaryError = null;
  let result = null;

  const ensureUnpatchedWorktree = () => {
    if (unpatchedAdded) return unpatchedDir;
    unpatchedRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'exact-stack-base-'));
    unpatchedDir = path.join(unpatchedRoot, 'wt');
    runGit(['worktree', 'add', '--detach', unpatchedDir, manifestBaseSha], { cwd: repoRoot });
    unpatchedAdded = true;
    return unpatchedDir;
  };

  try {
    runGit(['worktree', 'add', '--detach', wtDir, baseSha], { cwd: repoRoot });
    worktreeAdded = true;

    const dropped = [];
    const retainedClosedFailing = [];
    const retainedClosedUnverified = [];
    const kept = [];

    for (const patch of manifest.patches) {
      if (patch.issue === null) {
        kept.push({ patch, reason: 'unfiled' });
        continue;
      }
      const { state } = states.get(patch.issue);
      if (state === 'OPEN') {
        kept.push({ patch, reason: 'open' });
        continue;
      }
      if (!runTests) {
        dropped.push({ id: patch.id, issue: patch.issue, reason: 'closed' });
        continue;
      }
      const verifyCmd = getVerifyCmd(patch);
      if (!verifyCmd) {
        retainedClosedUnverified.push({ id: patch.id, issue: patch.issue, reason: 'no-verifier' });
        kept.push({ patch, reason: 'closed-unverified' });
        continue;
      }
      const targetRes = testRunner(verifyCmd, wtDir);
      if (!targetRes.ok) {
        const excerpt = (targetRes.output || '').trim().split('\n').slice(-5).join('\n');
        retainedClosedFailing.push({ id: patch.id, issue: patch.issue, testCmd: verifyCmd, code: targetRes.code, excerpt });
        kept.push({ patch, reason: 'closed-but-failing' });
        continue;
      }
      if (baseSha === manifestBaseSha) {
        retainedClosedUnverified.push({ id: patch.id, issue: patch.issue, testCmd: verifyCmd, reason: 'non-discriminating' });
        kept.push({ patch, reason: 'closed-unverified' });
        continue;
      }
      const unpatchedRes = testRunner(verifyCmd, ensureUnpatchedWorktree());
      const invalidNegativeControl = unpatchedRes.ok
        || unpatchedRes.spawnError === true
        || unpatchedRes.code === 126
        || unpatchedRes.code === 127
        || unpatchedRes.code === null
        || unpatchedRes.code < 0;
      if (invalidNegativeControl) {
        retainedClosedUnverified.push({
          id: patch.id,
          issue: patch.issue,
          testCmd: verifyCmd,
          reason: unpatchedRes.ok ? 'non-discriminating' : 'broken-verifier',
        });
        kept.push({ patch, reason: 'closed-unverified' });
        continue;
      }
      dropped.push({ id: patch.id, issue: patch.issue, reason: 'closed-verified', testCmd: verifyCmd });
    }

    const applied = [];
    const skippedEmpty = [];
    for (const { patch, reason } of kept) {
      for (const commit of patch.commits) {
        const pick = runGit(['cherry-pick', commit], { cwd: wtDir, allowFailure: true });
        if (!pick.ok) {
          const unmerged = runGit(['diff', '--name-only', '--diff-filter=U'], { cwd: wtDir, allowFailure: true })
            .stdout.trim().split('\n').filter(Boolean);
          const stagedClean = runGit(['diff', '--cached', '--quiet'], { cwd: wtDir, allowFailure: true }).ok;
          const isEmpty = unmerged.length === 0 && stagedClean && /empty|nothing to commit/i.test(pick.stderr + pick.stdout);
          if (isEmpty) {
            runGit(['cherry-pick', '--skip'], { cwd: wtDir, allowFailure: true });
            skippedEmpty.push({ patchId: patch.id, issue: patch.issue, commit });
            continue;
          }
          runGit(['cherry-pick', '--abort'], { cwd: wtDir, allowFailure: true });
          result = {
            ok: false,
            dryRun,
            base,
            baseSha,
            dropped,
            retainedClosedFailing,
            retainedClosedUnverified,
            applied,
            skippedEmpty,
            conflict: {
              patchId: patch.id,
              issue: patch.issue,
              commit,
              files: unmerged,
              stderr: pick.stderr.trim(),
            },
          };
          break;
        }
        const newSha = runGit(['rev-parse', 'HEAD'], { cwd: wtDir }).stdout.trim();
        const subject = runGit(['log', '-1', '--format=%s', 'HEAD'], { cwd: wtDir }).stdout.trim();
        applied.push({
          patchId: patch.id,
          reason,
          issue: patch.issue,
          originalCommit: commit,
          commit: newSha,
          subject,
          upstream: patch.issue === null
            ? 'not filed yet'
            : 'https://github.com/' + manifest.upstreamRepo + '/issues/' + patch.issue,
        });
      }
      if (result) break;
    }

    if (!result) {
      const headSha = runGit(['rev-parse', 'HEAD'], { cwd: wtDir }).stdout.trim();
      const pinData = {
        base: baseSha,
        head: headSha,
        patches: applied.map(({ commit, subject, upstream }) => ({ commit, subject, upstream })),
        meta: {
          stackVersion: manifest.version,
          upstreamRepo: manifest.upstreamRepo,
          syncedAt: new Date().toISOString(),
          dropped,
          retainedClosedFailing: retainedClosedFailing.map(({ id, issue, testCmd }) => ({ id, issue, testCmd })),
          retainedClosedUnverified: retainedClosedUnverified.map(({ id, issue, reason }) => ({ id, issue, reason })),
          skippedEmpty,
        },
      };

      if (!dryRun) {
        if (_beforePublish) _beforePublish({ headSha, pinOutPath, updateRef });
        let stagedPinPath = null;
        let refUpdated = false;
        try {
          // Stage and validate pin file before advancing any git ref.
          if (pinOutPath) {
            assertPinTargetWritable(pinOutPath);
            fs.mkdirSync(path.dirname(pinOutPath), { recursive: true });
            assertPinTargetWritable(pinOutPath);
            stagedPinPath = pinOutPath + '.tmp.' + process.pid + '.' + Date.now();
            fs.writeFileSync(stagedPinPath, JSON.stringify(pinData, null, 2) + '\n', 'utf8');
          }
          if (updateRef) {
            assertRefUpdatable(repoRoot, updateRef);
            runGit(['update-ref', '--no-deref', updateRef, headSha, expectedOldOid], { cwd: repoRoot });
            refUpdated = true;
          }
          if (stagedPinPath) {
            assertPinTargetWritable(pinOutPath);
            fs.renameSync(stagedPinPath, pinOutPath);
            stagedPinPath = null;
          }
        } catch (pubErr) {
          if (stagedPinPath) {
            try { fs.unlinkSync(stagedPinPath); } catch {}
          }
          if (refUpdated && updateRef) {
            const rbArgs = expectedOldOid === ZERO_OID
              ? ['update-ref', '--no-deref', '-d', updateRef, headSha]
              : ['update-ref', '--no-deref', updateRef, expectedOldOid, headSha];
            const rb = runGit(rbArgs, { cwd: repoRoot, allowFailure: true });
            if (!rb.ok) {
              throw new Error(pubErr.message + ' (ref rollback also failed: ' + (rb.stderr || rb.stdout).trim() + ')');
            }
          }
          throw pubErr;
        }
      }

      result = {
        ok: true,
        dryRun,
        base,
        baseSha,
        headSha,
        dropped,
        retainedClosedFailing,
        retainedClosedUnverified,
        applied,
        skippedEmpty,
        pinData,
        updatedRef: !dryRun ? updateRef : null,
        wrotePin: !dryRun ? writePin : null,
      };
    }
  } catch (err) {
    primaryError = err;
  } finally {
    const cleanupErrors = [];
    if (unpatchedRoot) {
      cleanupErrors.push(...removeTempWorktree(repoRoot, unpatchedRoot, unpatchedDir, unpatchedAdded));
    }
    cleanupErrors.push(...removeTempWorktree(repoRoot, wtRoot, wtDir, worktreeAdded));
    if (cleanupErrors.length) {
      const msg = 'Temp worktree cleanup failed: ' + cleanupErrors.join('; ');
      if (primaryError) {
        primaryError = new Error(primaryError.message + ' | ' + msg);
      } else {
        primaryError = new Error(msg);
      }
    }
  }
  if (primaryError) throw primaryError;
  return result;
}

export function formatSyncResult(res) {
  const lines = [
    'Exact stack sync (' + (res.dryRun ? 'dry-run' : 'apply') + ') on ' + res.base + ' (' + res.baseSha.slice(0, 10) + ')',
  ];
  if (res.dropped.length) {
    lines.push('Dropped (' + res.dropped.length + '):');
    for (const d of res.dropped) lines.push('  - ' + d.id + ' (#' + d.issue + ', ' + d.reason + ')');
  }
  if (res.retainedClosedFailing.length) {
    lines.push('Retained closed-but-failing (' + res.retainedClosedFailing.length + '):');
    for (const r of res.retainedClosedFailing) {
      lines.push('  - ' + r.id + ' (#' + r.issue + ', exit ' + r.code + ', cmd: ' + r.testCmd + ')');
    }
  }
  if (res.retainedClosedUnverified && res.retainedClosedUnverified.length) {
    lines.push('Retained closed-unverified (' + res.retainedClosedUnverified.length + '):');
    for (const r of res.retainedClosedUnverified) {
      lines.push('  - ' + r.id + ' (#' + r.issue + ', ' + r.reason + ', manual drop required)');
    }
  }
  if (res.skippedEmpty.length) {
    lines.push('Skipped already-upstream commits (' + res.skippedEmpty.length + '):');
    for (const s of res.skippedEmpty) lines.push('  - ' + s.patchId + ' ' + s.commit.slice(0, 10));
  }
  if (!res.ok) {
    const c = res.conflict;
    lines.push('');
    lines.push('CONFLICT in patch ' + c.patchId + (c.issue ? ' (#' + c.issue + ')' : '') + ' commit ' + c.commit.slice(0, 10) + ':');
    if (c.files.length) {
      for (const f of c.files) lines.push('  * ' + f);
    } else if (c.stderr) {
      lines.push('  ' + c.stderr.split('\n')[0]);
    }
    lines.push('Applied before conflict: ' + res.applied.length + ' commit(s). Temp worktree cleaned up.');
    return lines.join('\n');
  }
  lines.push('Replayed cleanly: ' + res.applied.length + ' commit(s) -> ' + res.headSha.slice(0, 10));
  if (res.updatedRef) lines.push('Updated ref: ' + res.updatedRef + ' -> ' + res.headSha.slice(0, 10));
  if (res.wrotePin) lines.push('Wrote pin: ' + res.wrotePin);
  return lines.join('\n');
}

export function buildIssueDiff({ repoRoot, manifestPath, patchId, maxDiffLines = 200 }) {
  const manifest = loadManifest(manifestPath);
  const patch = manifest.patches.find((p) => p.id === patchId);
  if (!patch) {
    const ids = manifest.patches.map((p) => p.id).join(', ');
    throw new Error('Unknown patch id "' + patchId + '". Available: ' + ids);
  }
  const issueLink = patch.issue === null
    ? 'Unfiled'
    : 'https://github.com/' + manifest.upstreamRepo + '/issues/' + patch.issue + ' (#' + patch.issue + ')';
  const verifyCmd = getVerifyCmd(patch);
  const out = [
    '## ' + patch.title,
    '',
    '- **Patch ID:** `' + patch.id + '`',
    '- **Upstream issue:** ' + issueLink,
    '- **Commits:** ' + patch.commits.map((c) => '`' + c.slice(0, 10) + '`').join(', '),
  ];
  if (patch.note) out.push('- **Note:** ' + patch.note);
  if (verifyCmd) out.push('- **Verify:** `' + verifyCmd + '`');
  for (const commit of patch.commits) {
    const meta = runGit(['show', '-s', '--format=%H%n%s%n%b', commit], { cwd: repoRoot }).stdout;
    const [sha, subject, ...bodyLines] = meta.split('\n');
    const stat = runGit(['show', '--stat', '--format=', commit], { cwd: repoRoot }).stdout.trim();
    const diff = runGit(['show', '--format=', commit], { cwd: repoRoot }).stdout.trimEnd();
    const diffLines = diff.split('\n');
    const clipped = diffLines.length > maxDiffLines
      ? diffLines.slice(0, maxDiffLines).concat(['... (' + (diffLines.length - maxDiffLines) + ' more lines truncated)'])
      : diffLines;
    out.push('', '### `' + sha.slice(0, 10) + '` ' + subject);
    const body = bodyLines.join('\n').trim();
    if (body) out.push('', body);
    out.push('', '```text', stat, '```', '', '```diff', ...clipped, '```');
  }
  return out.join('\n');
}

function isAncestor(repoRoot, ancestor, descendant) {
  return runGit(['merge-base', '--is-ancestor', ancestor, descendant], { cwd: repoRoot, allowFailure: true }).ok;
}

function patchIdsInRange(repoRoot, rangeSpec) {
  const log = runGit(['log', '-p', '--no-renames', '--no-merges', rangeSpec], { cwd: repoRoot, allowFailure: true });
  if (!log.ok || !log.stdout.trim()) return [];
  const pids = runGit(['patch-id', '--stable'], { cwd: repoRoot, input: log.stdout, allowFailure: true });
  if (!pids.ok) return [];
  return pids.stdout.trim().split('\n').filter(Boolean).map((l) => l.split(/\s+/)[0]);
}

function matchesStackPatchIds(repoRoot, refSha, baseSha, stackPatchIds) {
  if (!stackPatchIds || stackPatchIds.size === 0) return false;
  const countRes = runGit(['rev-list', '--no-merges', '--count', baseSha + '..' + refSha], { cwd: repoRoot, allowFailure: true });
  const count = countRes.ok ? Number(countRes.stdout.trim()) : 0;
  if (count <= 0 || count > 50) return false;
  const ids = patchIdsInRange(repoRoot, baseSha + '..' + refSha);
  return ids.length > 0 && ids.every((id) => stackPatchIds.has(id));
}

export function getPruneReport({ repoRoot, manifestPath, base = DEFAULT_BASE, stackRef = null }) {
  let resolvedStackRef = stackRef;
  if (!resolvedStackRef && fs.existsSync(manifestPath)) {
    resolvedStackRef = loadManifest(manifestPath).stackRef || null;
  }
  const baseSha = runGit(['rev-parse', '--verify', base + '^{commit}'], { cwd: repoRoot }).stdout.trim();
  let stackSha = null;
  if (resolvedStackRef) {
    const r = runGit(['rev-parse', '--verify', resolvedStackRef + '^{commit}'], { cwd: repoRoot, allowFailure: true });
    if (r.ok) stackSha = r.stdout.trim();
  }
  const stackPatchIds = stackSha ? new Set(patchIdsInRange(repoRoot, baseSha + '..' + stackSha)) : null;
  const patchIdCache = new Map();
  const isPatchIdCandidate = (sha) => {
    if (!patchIdCache.has(sha)) {
      patchIdCache.set(sha, matchesStackPatchIds(repoRoot, sha, baseSha, stackPatchIds));
    }
    return patchIdCache.get(sha);
  };
  const currentBranch = runGit(['rev-parse', '--abbrev-ref', 'HEAD'], { cwd: repoRoot }).stdout.trim();
  const currentTop = fs.realpathSync(runGit(['rev-parse', '--show-toplevel'], { cwd: repoRoot }).stdout.trim());

  const branchOut = runGit(
    ['for-each-ref', '--format=%(refname:short)\t%(objectname)\t%(committerdate:short)', 'refs/heads'],
    { cwd: repoRoot }
  ).stdout.trim();
  const branches = branchOut ? branchOut.split('\n').map((line) => {
    const [name, sha, date] = line.split('\t');
    let status = 'active';
    if (name === 'main' || name === 'master' || name === currentBranch || name === resolvedStackRef) {
      status = 'protected';
    } else if (isAncestor(repoRoot, sha, baseSha)) {
      status = 'merged-into-base';
    } else if (stackSha && isAncestor(repoRoot, sha, stackSha)) {
      status = 'superseded-by-stack';
    } else if (isPatchIdCandidate(sha)) {
      status = 'patch-id-candidate';
    }
    return { name, sha, date, status };
  }) : [];

  const wtEntries = parseWorktrees(runGit(['worktree', 'list', '--porcelain'], { cwd: repoRoot }).stdout);
  const worktrees = wtEntries.map((wt, idx) => {
    const exists = fs.existsSync(wt.path);
    const realPath = exists ? fs.realpathSync(wt.path) : wt.path;
    const missing = !exists || wt.prunable;
    let status = 'active';
    if (idx === 0 || realPath === currentTop) {
      status = 'protected';
    } else if (wt.head && isAncestor(repoRoot, wt.head, baseSha)) {
      status = 'merged-into-base';
    } else if (wt.head && stackSha && isAncestor(repoRoot, wt.head, stackSha)) {
      status = 'superseded-by-stack';
    } else if (missing) {
      status = 'missing-unmerged';
    } else if (wt.head && isPatchIdCandidate(wt.head)) {
      status = 'patch-id-candidate';
    }
    const checkDirty = exists && (status === 'merged-into-base' || status === 'superseded-by-stack');
    const dirty = checkDirty
      ? runGit(['--no-optional-locks', 'status', '--porcelain'], { cwd: wt.path, allowFailure: true }).stdout.trim().length > 0
      : null;
    return { ...wt, exists, missing, dirty, status };
  });

  return { base, baseSha, stackRef: resolvedStackRef, stackSha, branches, worktrees };
}

export function formatPruneReport(report) {
  const isPrunable = (s) => s === 'merged-into-base' || s === 'superseded-by-stack';
  const lines = [
    'Exact stack prune report (read-only)',
    '  base     : ' + report.base + ' (' + report.baseSha.slice(0, 10) + ')',
    '  stack ref: ' + (report.stackRef ? report.stackRef + (report.stackSha ? ' (' + report.stackSha.slice(0, 10) + ')' : ' (not found)') : 'none'),
    '',
  ];
  const prunableBranches = report.branches.filter((b) => isPrunable(b.status));
  lines.push('Prunable local branches (ancestry-verified, ' + prunableBranches.length + ' / ' + report.branches.length + '):');
  for (const b of prunableBranches) {
    lines.push('  - ' + b.name + ' (' + b.sha.slice(0, 10) + ', ' + b.date + ') [' + b.status + ']');
  }
  const candidateBranches = report.branches.filter((b) => b.status === 'patch-id-candidate');
  if (candidateBranches.length) {
    lines.push('', 'Unverified patch-id branch candidates (manual diff review required, ' + candidateBranches.length + '):');
    for (const b of candidateBranches) {
      lines.push('  - ' + b.name + ' (' + b.sha.slice(0, 10) + ', ' + b.date + ') [patch-id-candidate]');
    }
  }
  const activeBranches = report.branches.filter((b) => b.status === 'active' || b.status === 'protected');
  lines.push('', 'Active / protected branches (' + activeBranches.length + '):');
  for (const b of activeBranches) {
    lines.push('  - ' + b.name + ' (' + b.sha.slice(0, 10) + ', ' + b.date + ') [' + b.status + ']');
  }
  const fmtWt = (w) => {
    const label = w.branch || '(detached)';
    const missingTag = w.missing ? ', missing' : '';
    const dirtyTag = w.dirty === null ? '' : (w.dirty ? ', DIRTY' : ', clean');
    return '  - ' + w.path + ' [' + label + ', ' + (w.head || '').slice(0, 10) + missingTag + dirtyTag + '] [' + w.status + ']';
  };
  const prunableWts = report.worktrees.filter((w) => isPrunable(w.status));
  lines.push('', 'Prunable worktrees (ancestry-verified, ' + prunableWts.length + ' / ' + report.worktrees.length + '):');
  for (const w of prunableWts) lines.push(fmtWt(w));
  const missingWts = report.worktrees.filter((w) => w.status === 'missing-unmerged');
  if (missingWts.length) {
    lines.push('', 'Missing/offline worktrees (unmerged — verify before pruning, ' + missingWts.length + '):');
    for (const w of missingWts) lines.push(fmtWt(w));
  }
  const candidateWts = report.worktrees.filter((w) => w.status === 'patch-id-candidate');
  if (candidateWts.length) {
    lines.push('', 'Unverified patch-id worktree candidates (manual diff review required, ' + candidateWts.length + '):');
    for (const w of candidateWts) lines.push(fmtWt(w));
  }
  const activeWts = report.worktrees.filter((w) => w.status === 'active' || w.status === 'protected');
  lines.push('', 'Active / protected worktrees (' + activeWts.length + '):');
  for (const w of activeWts) lines.push(fmtWt(w));
  return lines.join('\n');
}

export function parseArgs(argv) {
  const opts = {
    mode: null,
    base: DEFAULT_BASE,
    dryRun: false,
    runTests: false,
    writePin: null,
    updateRef: null,
    issueDiffId: null,
    manifest: DEFAULT_MANIFEST_REL,
    stackRef: null,
  };
  const nextVal = (flag, i) => {
    if (i + 1 >= argv.length || argv[i + 1].startsWith('--')) {
      throw new Error('Missing value for ' + flag);
    }
    return argv[i + 1];
  };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '--help' || arg === '-h') { opts.mode = 'help'; continue; }
    if (arg === '--status') { opts.mode = 'status'; continue; }
    if (arg === '--sync') { opts.mode = 'sync'; continue; }
    if (arg === '--prune-report') { opts.mode = 'prune-report'; continue; }
    if (arg === '--issue-diff') { opts.mode = 'issue-diff'; opts.issueDiffId = nextVal(arg, i); i++; continue; }
    if (arg === '--base') { opts.base = nextVal(arg, i); i++; continue; }
    if (arg === '--dry-run') { opts.dryRun = true; continue; }
    if (arg === '--run-tests') { opts.runTests = true; continue; }
    if (arg === '--write-pin') { opts.writePin = nextVal(arg, i); i++; continue; }
    if (arg === '--update-ref') { opts.updateRef = nextVal(arg, i); i++; continue; }
    if (arg === '--manifest') { opts.manifest = nextVal(arg, i); i++; continue; }
    if (arg === '--stack-ref') { opts.stackRef = nextVal(arg, i); i++; continue; }
    throw new Error('Unknown argument: ' + arg);
  }
  return opts;
}

function usage() {
  return [
    'Usage: node .exact-stack/sync.mjs <mode> [options]',
    '',
    'Modes:',
    '  --status                    Show base, commits behind, and live GitHub issue states',
    '  --sync                      Replay open/unfiled patches in a temp detached worktree',
    '  --issue-diff <patch-id>     Print Markdown summary and diff snippet for a patch',
    '  --prune-report              Read-only report of ancestry-merged/superseded branches and worktrees',
    '',
    'Options:',
    '  --base <ref>                Target base ref (default: origin/main)',
    '  --dry-run                   Simulate --sync without updating refs or writing pin files',
    '  --run-tests                 Require discriminating verifier (fails on manifest.base, passes on --base) before dropping CLOSED issues',
    '  --write-pin <path>          Write exact-pin.json-compatible output when --sync succeeds',
    '  --update-ref <ref>          Atomically update an unchecked-out non-protected git ref on success',
    '  --manifest <path>           Path to manifest.json (default: .exact-stack/manifest.json)',
    '  --stack-ref <ref>           Override stack ref used by --prune-report',
  ].join('\n');
}

function main() {
  let opts;
  try {
    opts = parseArgs(process.argv.slice(2));
  } catch (err) {
    console.error('Error: ' + err.message + '\n\n' + usage());
    process.exit(2);
  }
  if (!opts.mode || opts.mode === 'help') {
    console.log(usage());
    process.exit(opts.mode === 'help' ? 0 : 2);
  }
  const repoRoot = runGit(['rev-parse', '--show-toplevel'], { cwd: process.cwd() }).stdout.trim();
  const manifestPath = path.resolve(repoRoot, opts.manifest);
  try {
    if (opts.mode === 'status') {
      const st = getStatus({ repoRoot, manifestPath, base: opts.base });
      console.log(formatStatus(st));
      return;
    }
    if (opts.mode === 'sync') {
      const res = syncStack({
        repoRoot,
        manifestPath,
        base: opts.base,
        dryRun: opts.dryRun,
        runTests: opts.runTests,
        writePin: opts.writePin,
        updateRef: opts.updateRef,
      });
      console.log(formatSyncResult(res));
      if (!res.ok) process.exit(1);
      return;
    }
    if (opts.mode === 'issue-diff') {
      console.log(buildIssueDiff({ repoRoot, manifestPath, patchId: opts.issueDiffId }));
      return;
    }
    if (opts.mode === 'prune-report') {
      const rep = getPruneReport({ repoRoot, manifestPath, base: opts.base, stackRef: opts.stackRef });
      console.log(formatPruneReport(rep));
      return;
    }
  } catch (err) {
    console.error('Error: ' + err.message);
    process.exit(1);
  }
}

const isDirectRun = process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url));
if (isDirectRun) main();
