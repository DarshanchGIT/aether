import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import type { DirectoryEntry, DirectoryListingResponse } from './types.js';

/**
 * Lists subdirectories at `requestedPath` (defaulting to the user's home directory),
 * detecting whether each subdirectory is a Git repository.
 */
export async function listDirectories(requestedPath?: string): Promise<DirectoryListingResponse> {
  const basePath = requestedPath && requestedPath.trim().length > 0 ? requestedPath.trim() : os.homedir();
  const expanded =
    basePath === '~'
      ? os.homedir()
      : basePath.startsWith('~/')
        ? path.join(os.homedir(), basePath.slice(2))
        : basePath;

  const resolved = path.resolve(expanded);
  const stat = await fs.stat(resolved);
  if (!stat.isDirectory()) {
    const err = new Error(`Path is not a directory: ${resolved}`) as Error & { statusCode?: number };
    err.statusCode = 400;
    throw err;
  }

  const parsed = path.parse(resolved);
  const parent = resolved === parsed.root ? null : path.dirname(resolved);

  const dirents = await fs.readdir(resolved, { withFileTypes: true });
  const dirNames: string[] = [];

  for (const entry of dirents) {
    if (entry.name.startsWith('.')) continue;
    if (entry.isDirectory()) {
      dirNames.push(entry.name);
    } else if (entry.isSymbolicLink()) {
      try {
        const targetStat = await fs.stat(path.join(resolved, entry.name));
        if (targetStat.isDirectory()) {
          dirNames.push(entry.name);
        }
      } catch {
        // Ignore broken symlinks
      }
    }
  }

  dirNames.sort((a, b) => a.localeCompare(b, undefined, { sensitivity: 'base' }));

  const entries: DirectoryEntry[] = await Promise.all(
    dirNames.map(async (name) => {
      const fullPath = path.join(resolved, name);
      let isGitRepo = false;
      try {
        await fs.access(path.join(fullPath, '.git'));
        isGitRepo = true;
      } catch {
        isGitRepo = false;
      }
      return {
        name,
        path: fullPath,
        isGitRepo,
      };
    }),
  );

  return {
    current: resolved,
    parent,
    entries,
  };
}
