const WRAPPER_TAG_NAMES = [
  'ADDITIONAL_METADATA',
  'USER_SETTINGS_CHANGE',
  'SYSTEM_MESSAGE',
  'system-reminder',
  'ide_opened_file',
  'ide_selection',
  'local-command-caveat',
  'local-command-stdout',
  'command-message',
  'command-args',
  'task-notification',
];

const WRAPPER_BLOCK_REGEX = new RegExp(
  `<(${WRAPPER_TAG_NAMES.join('|')})(?:\\s[^>]*)?>[\\s\\S]*?<\\/\\1>`,
  'gi',
);

const ORPHAN_KNOWN_TAG_REGEX = new RegExp(
  `<\\/?(?:${WRAPPER_TAG_NAMES.join('|')}|USER_REQUEST|command-name)(?:\\s[^>]*)?>`,
  'gi',
);

const USER_REQUEST_REGEX = /<USER_REQUEST(?:\s[^>]*)?>([\s\S]*?)<\/USER_REQUEST>/gi;
const COMMAND_NAME_REGEX = /<command-name(?:\s[^>]*)?>([\s\S]*?)<\/command-name>/gi;
const EMPTY_PAIRED_TAG_REGEX = /<([a-zA-Z][a-zA-Z0-9_-]*)(?:\s[^>]*)?>\s*<\/\1>/g;
const LEADING_EMPTY_WRAPPER_REGEX =
  /^(?:\s*(?:<\/[a-zA-Z][a-zA-Z0-9_-]*>|<[a-zA-Z0-9]+[-_][a-zA-Z0-9_-]*(?:\s[^>]*)?\/?>|<[A-Z][A-Z0-9_]{2,}(?:\s[^>]*)?\/?>))+\s*/;
const TRAILING_EMPTY_WRAPPER_REGEX =
  /\s*(?:(?:<\/[a-zA-Z][a-zA-Z0-9_-]*>|<[a-zA-Z0-9]+[-_][a-zA-Z0-9_-]*(?:\s[^>]*)?\/?>|<[A-Z][A-Z0-9_]{2,}(?:\s[^>]*)?\/?>)\s*)+$/;

/**
 * Extracts fenced code blocks (` ```...``` `) and inline code spans (`` `...` ``)
 * into collision-free placeholders so XML/HTML sanitization only touches prose.
 */
function protectCodeSegments(input: string): {
  masked: string;
  restore: (text: string) => string;
} {
  const segments: string[] = [];
  let sentinel = '\u0000AETHER_CODE_';
  while (input.includes(sentinel)) {
    sentinel = `\u0000AETHER_CODE_${Math.random().toString(36).slice(2)}_`;
  }

  // Match fenced code blocks (3+ backticks) first, then inline backtick spans.
  const codePattern = /(`{3,})[^\n]*\n[\s\S]*?\1|`{3,}[^`\n]*`{3,}|`[^`\n]+`/g;
  const masked = input.replace(codePattern, (match) => {
    const idx = segments.length;
    segments.push(match);
    return `${sentinel}${idx}\u0000`;
  });

  const restoreRegex = new RegExp(
    `${sentinel.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(\\d+)\u0000`,
    'g',
  );

  return {
    masked,
    restore: (text: string) =>
      text.replace(restoreRegex, (_m, idxStr: string) => {
        const idx = Number(idxStr);
        return segments[idx] ?? '';
      }),
  };
}

/**
 * Strips internal Claude/IDE/Antigravity XML/HTML wrapper tags from transcript
 * prose while preserving fenced code blocks and inline code spans untouched.
 */
export function sanitizeTranscriptText(raw: string): string {
  if (!raw || typeof raw !== 'string') return '';

  const { masked, restore } = protectCodeSegments(raw);
  let text = masked.replace(/\r\n/g, '\n');

  // If <USER_REQUEST> is present, extract only the inner user request(s)
  // and discard surrounding harness metadata (<ADDITIONAL_METADATA>, etc.).
  const userRequestMatches: string[] = [];
  let sawUserRequest = false;
  USER_REQUEST_REGEX.lastIndex = 0;
  let match: RegExpExecArray | null;
  while ((match = USER_REQUEST_REGEX.exec(text)) !== null) {
    sawUserRequest = true;
    const inner = match[1].trim();
    if (inner) {
      userRequestMatches.push(inner);
    }
  }

  if (sawUserRequest) {
    text = userRequestMatches.join('\n\n');
  }

  // Strip internal wrapper blocks completely and unwrap <command-name>.
  text = text.replace(WRAPPER_BLOCK_REGEX, '');
  text = text.replace(COMMAND_NAME_REGEX, '$1');
  text = text.replace(ORPHAN_KNOWN_TAG_REGEX, '');

  // Clean up empty paired XML/HTML tags (e.g. <foo></foo>) iteratively.
  let prev: string;
  do {
    prev = text;
    text = text.replace(EMPTY_PAIRED_TAG_REGEX, '');
  } while (text !== prev);

  // Trim residual empty wrapper tags at the start or end.
  text = text.replace(LEADING_EMPTY_WRAPPER_REGEX, '');
  text = text.replace(TRAILING_EMPTY_WRAPPER_REGEX, '');

  // Collapse 3+ consecutive newlines (2+ blank lines) down to 2 newlines (1 blank line).
  text = text.replace(/\n{3,}/g, '\n\n').trim();

  return restore(text);
}
