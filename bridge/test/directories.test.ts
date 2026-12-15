import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { listDirectories } from '../src/directories.js';

const tempDirs: string[] = [];

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

describe('listDirectories', () => {
  it('lists sorted subdirectories with isGitRepo detection and ignores hidden folders & files', async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'aether-dirs-'));
    tempDirs.push(root);

    fs.mkdirSync(path.join(root, 'beta-repo', '.git'), { recursive: true });
    fs.mkdirSync(path.join(root, 'alpha-plain'), { recursive: true });
    fs.mkdirSync(path.join(root, '.hidden-dir'), { recursive: true });
    fs.writeFileSync(path.join(root, 'readme.md'), '# hi\n', 'utf8');

    const res = await listDirectories(root);
    expect(res.current).toBe(root);
    expect(res.parent).toBe(path.dirname(root));
    expect(res.entries).toEqual([
      {
        name: 'alpha-plain',
        path: path.join(root, 'alpha-plain'),
        isGitRepo: false,
      },
      {
        name: 'beta-repo',
        path: path.join(root, 'beta-repo'),
        isGitRepo: true,
      },
    ]);
  });
});
