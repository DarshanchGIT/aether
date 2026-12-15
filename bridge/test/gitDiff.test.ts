import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { getGitDiff, getGitDiffStats, parseUnifiedDiff } from '../src/gitDiff.js';

const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

describe('gitDiff', () => {
  it('parses unified diff hunks, statuses, and line numbers accurately', () => {
    const sample = [
      'diff --git a/src/app.ts b/src/app.ts',
      'index 1111111..2222222 100644',
      '--- a/src/app.ts',
      '+++ b/src/app.ts',
      '@@ -10,4 +10,5 @@ export function hello() {',
      ' const a = 1;',
      '-const b = 2;',
      '+const b = 3;',
      '+const c = 4;',
      ' return a + b;',
      'diff --git a/old.txt b/new.txt',
      'similarity index 100%',
      'rename from old.txt',
      'rename to new.txt',
    ].join('\n');

    const files = parseUnifiedDiff(sample);
    expect(files).toHaveLength(2);

    expect(files[0]).toEqual({
      path: 'src/app.ts',
      status: 'modified',
      added: 2,
      deleted: 1,
      hunks: [
        {
          header: '@@ -10,4 +10,5 @@',
          lines: [
            { kind: 'ctx', lineNumber: '10', text: 'const a = 1;' },
            { kind: 'del', lineNumber: '11', text: 'const b = 2;' },
            { kind: 'add', lineNumber: '11', text: 'const b = 3;' },
            { kind: 'add', lineNumber: '12', text: 'const c = 4;' },
            { kind: 'ctx', lineNumber: '13', text: 'return a + b;' },
          ],
        },
      ],
    });

    expect(files[1]).toEqual({
      path: 'new.txt',
      status: 'renamed',
      added: 0,
      deleted: 0,
      hunks: [],
    });
  });

  it('computes branch, modified files, and untracked files in a real git repo', async () => {
    const repo = makeTempDir('aether-git-');
    execFileSync('git', ['init', '-b', 'main'], { cwd: repo });
    execFileSync('git', ['config', 'user.email', 'test@example.com'], { cwd: repo });
    execFileSync('git', ['config', 'user.name', 'Test User'], { cwd: repo });

    fs.writeFileSync(path.join(repo, 'index.ts'), 'line1\nline2\nline3\n', 'utf8');
    execFileSync('git', ['add', 'index.ts'], { cwd: repo });
    execFileSync('git', ['commit', '-m', 'init'], { cwd: repo });

    fs.writeFileSync(path.join(repo, 'index.ts'), 'line1\nline2-edited\nline3\nline4\n', 'utf8');
    fs.writeFileSync(path.join(repo, 'extra.ts'), 'export const x = 1;\nexport const y = 2;\n', 'utf8');

    const diff = await getGitDiff(repo);
    expect(diff.branch).toBe('main');
    expect(diff.totalAdded).toBe(4);
    expect(diff.totalDeleted).toBe(1);

    const indexDiff = diff.files.find((f) => f.path === 'index.ts');
    const extraDiff = diff.files.find((f) => f.path === 'extra.ts');

    expect(indexDiff).toBeDefined();
    expect(indexDiff?.status).toBe('modified');
    expect(indexDiff?.added).toBe(2);
    expect(indexDiff?.deleted).toBe(1);

    expect(extraDiff).toBeDefined();
    expect(extraDiff?.status).toBe('added');
    expect(extraDiff?.added).toBe(2);
    expect(extraDiff?.deleted).toBe(0);
    expect(extraDiff?.hunks[0]?.header).toBe('@@ -0,0 +1,2 @@');

    const stats = await getGitDiffStats(repo);
    expect(stats).toEqual({ files: 2, added: 4, deleted: 1, branch: 'main' });
  });

  it('reports branch name on clean repos and null branch for detached HEAD or non-git dirs', async () => {
    const nonGit = makeTempDir('aether-non-git-');
    expect(await getGitDiffStats(nonGit)).toBeNull();

    const repo = makeTempDir('aether-git-clean-');
    execFileSync('git', ['init', '-b', 'feat/branch-chip'], { cwd: repo });
    execFileSync('git', ['config', 'user.email', 'test@example.com'], { cwd: repo });
    execFileSync('git', ['config', 'user.name', 'Test User'], { cwd: repo });

    fs.writeFileSync(path.join(repo, 'README.md'), '# Aether\n', 'utf8');
    execFileSync('git', ['add', 'README.md'], { cwd: repo });
    execFileSync('git', ['commit', '-m', 'init'], { cwd: repo });

    expect(await getGitDiffStats(repo)).toEqual({
      files: 0,
      added: 0,
      deleted: 0,
      branch: 'feat/branch-chip',
    });

    const sha = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: repo, encoding: 'utf8' }).trim();
    execFileSync('git', ['checkout', '--detach', sha], { cwd: repo });
    expect(await getGitDiffStats(repo)).toBeNull();

    fs.writeFileSync(path.join(repo, 'README.md'), '# Aether\nupdated\n', 'utf8');
    expect(await getGitDiffStats(repo)).toEqual({
      files: 1,
      added: 1,
      deleted: 0,
      branch: null,
    });
  });
});
