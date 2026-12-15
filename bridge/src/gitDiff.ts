import { execFile } from 'node:child_process';
import fs from 'node:fs/promises';
import path from 'node:path';
import { promisify } from 'node:util';
import type { DiffHunk, DiffHunkLine, DiffStats, FileDiff, GitDiffResponse } from './types.js';

const execFileAsync = promisify(execFile);

const GIT_TIMEOUT_MS = 5000;
const GIT_BRANCH_TIMEOUT_MS = 2000;
const MAX_UNTRACKED_BYTES = 256 * 1024;

async function runGit(
  cwd: string,
  args: string[],
  timeoutMs = GIT_TIMEOUT_MS,
): Promise<{ stdout: string; ok: boolean }> {
  try {
    const { stdout } = await execFileAsync('git', args, {
      cwd,
      timeout: timeoutMs,
      maxBuffer: 8 * 1024 * 1024,
    });
    return { stdout, ok: true };
  } catch {
    return { stdout: '', ok: false };
  }
}

function normalizeBranchName(rawBranch: string): string | null {
  const trimmed = rawBranch.trim();
  if (!trimmed || trimmed === 'HEAD') return null;
  return trimmed;
}

function unquoteGitPath(rawPath: string): string {
  const trimmed = rawPath.trim();
  if (trimmed.startsWith('"') && trimmed.endsWith('"')) {
    return trimmed
      .slice(1, -1)
      .replace(/\\"/g, '"')
      .replace(/\\\\/g, '\\');
  }
  return trimmed;
}

function normalizeDiffHeaderPath(raw: string): string {
  const cleaned = unquoteGitPath(raw);
  if (cleaned.startsWith('a/') || cleaned.startsWith('b/')) {
    return cleaned.slice(2);
  }
  return cleaned;
}

/**
 * Parses `git diff` unified diff output into structured FileDiff entries.
 */
export function parseUnifiedDiff(diffText: string): FileDiff[] {
  if (!diffText.trim()) return [];

  const files: FileDiff[] = [];
  const lines = diffText.split(/\r?\n/);

  let currentFile: FileDiff | null = null;
  let currentHunk: DiffHunk | null = null;
  let oldLine = 0;
  let newLine = 0;

  const flushHunk = () => {
    if (currentFile && currentHunk) {
      currentFile.hunks.push(currentHunk);
      currentHunk = null;
    }
  };

  const flushFile = () => {
    flushHunk();
    if (currentFile) {
      files.push(currentFile);
      currentFile = null;
    }
  };

  for (const line of lines) {
    if (line.startsWith('diff --git ')) {
      flushFile();
      const match = /^diff --git ("[^"]+"|\S+) ("[^"]+"|\S+)$/.exec(line);
      const bPath = match ? normalizeDiffHeaderPath(match[2]) : '';
      currentFile = {
        path: bPath,
        status: 'modified',
        added: 0,
        deleted: 0,
        hunks: [],
      };
      continue;
    }

    if (!currentFile) continue;

    if (line.startsWith('new file mode ')) {
      currentFile.status = 'added';
      continue;
    }
    if (line.startsWith('deleted file mode ')) {
      currentFile.status = 'deleted';
      continue;
    }
    if (line.startsWith('rename from ')) {
      currentFile.status = 'renamed';
      continue;
    }
    if (line.startsWith('rename to ')) {
      currentFile.status = 'renamed';
      currentFile.path = unquoteGitPath(line.slice('rename to '.length));
      continue;
    }
    if (line.startsWith('--- ')) {
      continue;
    }
    if (line.startsWith('+++ ')) {
      const target = line.slice(4).trim();
      if (target !== '/dev/null') {
        currentFile.path = normalizeDiffHeaderPath(target);
      }
      continue;
    }

    if (line.startsWith('@@ ')) {
      flushHunk();
      const hunkMatch = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(line);
      oldLine = hunkMatch ? Number.parseInt(hunkMatch[1], 10) : 1;
      newLine = hunkMatch ? Number.parseInt(hunkMatch[2], 10) : 1;
      const headerMatch = /^(@@ -\d+(?:,\d+)? \+\d+(?:,\d+)? @@)/.exec(line);
      currentHunk = {
        header: headerMatch ? headerMatch[1] : line,
        lines: [],
      };
      continue;
    }

    if (!currentHunk) continue;

    if (line.startsWith('+')) {
      const hunkLine: DiffHunkLine = {
        kind: 'add',
        lineNumber: String(newLine),
        text: line.slice(1),
      };
      currentHunk.lines.push(hunkLine);
      currentFile.added += 1;
      newLine += 1;
    } else if (line.startsWith('-')) {
      const hunkLine: DiffHunkLine = {
        kind: 'del',
        lineNumber: String(oldLine),
        text: line.slice(1),
      };
      currentHunk.lines.push(hunkLine);
      currentFile.deleted += 1;
      oldLine += 1;
    } else if (line.startsWith(' ')) {
      const hunkLine: DiffHunkLine = {
        kind: 'ctx',
        lineNumber: String(newLine),
        text: line.slice(1),
      };
      currentHunk.lines.push(hunkLine);
      oldLine += 1;
      newLine += 1;
    }
  }

  flushFile();
  return files;
}

async function buildUntrackedFileDiff(cwd: string, relPath: string): Promise<FileDiff> {
  const fullPath = path.join(cwd, relPath);
  try {
    const stat = await fs.stat(fullPath);
    if (!stat.isFile() || stat.size > MAX_UNTRACKED_BYTES) {
      return {
        path: relPath,
        status: 'added',
        added: 0,
        deleted: 0,
        hunks: [],
      };
    }

    const buf = await fs.readFile(fullPath);
    // Skip binary files containing null bytes
    if (buf.includes(0)) {
      return {
        path: relPath,
        status: 'added',
        added: 0,
        deleted: 0,
        hunks: [],
      };
    }

    const text = buf.toString('utf8');
    const rawLines = text.length === 0 ? [] : text.replace(/\r?\n$/, '').split(/\r?\n/);
    const hunkLines: DiffHunkLine[] = rawLines.map((lineText, index) => ({
      kind: 'add',
      lineNumber: String(index + 1),
      text: lineText,
    }));

    return {
      path: relPath,
      status: 'added',
      added: hunkLines.length,
      deleted: 0,
      hunks:
        hunkLines.length > 0
          ? [
              {
                header: `@@ -0,0 +1,${hunkLines.length} @@`,
                lines: hunkLines,
              },
            ]
          : [],
    };
  } catch {
    return {
      path: relPath,
      status: 'added',
      added: 0,
      deleted: 0,
      hunks: [],
    };
  }
}

export async function getGitDiff(cwd: string): Promise<GitDiffResponse> {
  if (!cwd) {
    return { branch: '', files: [], totalAdded: 0, totalDeleted: 0 };
  }

  const insideRes = await runGit(cwd, ['rev-parse', '--is-inside-work-tree']);
  if (!insideRes.ok || insideRes.stdout.trim() !== 'true') {
    return { branch: '', files: [], totalAdded: 0, totalDeleted: 0 };
  }

  const [branchRes, statusRes, hasHeadRes] = await Promise.all([
    runGit(cwd, ['rev-parse', '--abbrev-ref', 'HEAD'], GIT_BRANCH_TIMEOUT_MS),
    runGit(cwd, ['status', '--porcelain', '-uall']),
    runGit(cwd, ['rev-parse', '--verify', 'HEAD']),
  ]);

  const branch = branchRes.ok ? branchRes.stdout.trim() : 'HEAD';

  let parsedFiles: FileDiff[] = [];
  if (hasHeadRes.ok) {
    const diffRes = await runGit(cwd, ['diff', 'HEAD', '--unified=3', '--no-color']);
    parsedFiles = parseUnifiedDiff(diffRes.stdout);
  } else {
    const [unstagedRes, cachedRes] = await Promise.all([
      runGit(cwd, ['diff', '--unified=3', '--no-color']),
      runGit(cwd, ['diff', '--cached', '--unified=3', '--no-color']),
    ]);
    parsedFiles = [
      ...parseUnifiedDiff(cachedRes.stdout),
      ...parseUnifiedDiff(unstagedRes.stdout),
    ];
  }

  const seenPaths = new Set(parsedFiles.map((f) => f.path));
  const untrackedPaths: string[] = [];

  if (statusRes.ok) {
    for (const rawLine of statusRes.stdout.split(/\r?\n/)) {
      if (rawLine.length < 4) continue;
      const xy = rawLine.slice(0, 2);
      const rawPath = rawLine.slice(3);
      if (xy === '??') {
        const cleanPath = unquoteGitPath(rawPath);
        if (!seenPaths.has(cleanPath)) {
          untrackedPaths.push(cleanPath);
          seenPaths.add(cleanPath);
        }
      }
    }
  }

  const untrackedDiffs = await Promise.all(
    untrackedPaths.map((relPath) => buildUntrackedFileDiff(cwd, relPath)),
  );

  const files = [...parsedFiles, ...untrackedDiffs];
  let totalAdded = 0;
  let totalDeleted = 0;
  for (const file of files) {
    totalAdded += file.added;
    totalDeleted += file.deleted;
  }

  return {
    branch,
    files,
    totalAdded,
    totalDeleted,
  };
}

export async function getGitDiffStats(cwd: string): Promise<DiffStats | null> {
  if (!cwd) return null;
  const diff = await getGitDiff(cwd);
  const branch = normalizeBranchName(diff.branch);
  if (!branch && diff.files.length === 0) {
    return null;
  }
  return {
    files: diff.files.length,
    added: diff.totalAdded,
    deleted: diff.totalDeleted,
    branch,
  };
}
