import { describe, expect, it } from 'vitest';
import { sanitizeTranscriptText } from '../src/sanitize.js';

describe('sanitizeTranscriptText', () => {
  it('extracts USER_REQUEST and strips surrounding harness metadata', () => {
    const raw = [
      '<USER_SETTINGS_CHANGE>model=gemini-pro</USER_SETTINGS_CHANGE>',
      '<USER_REQUEST>',
      'Fix the auth middleware bug',
      '</USER_REQUEST>',
      '<ADDITIONAL_METADATA>',
      'The current local time is: 2026-12-13T12:00:00Z',
      '</ADDITIONAL_METADATA>',
      '<SYSTEM_MESSAGE>internal note</SYSTEM_MESSAGE>',
    ].join('\n');

    expect(sanitizeTranscriptText(raw)).toBe('Fix the auth middleware bug');
  });

  it('strips Claude/IDE wrapper blocks and unwraps command-name', () => {
    const raw = [
      '<local-command-caveat>caveat</local-command-caveat>',
      '<ide_opened_file>The user opened /tmp/a.ts</ide_opened_file>',
      '<ide_selection>line 1-5</ide_selection>',
      '<system-reminder>Do not leak this reminder</system-reminder>',
      '<command-name>/compact</command-name>',
      '<command-message>compact</command-message>',
      '<command-args>focus on api</command-args>',
      '<local-command-stdout>Done</local-command-stdout>',
      '<task-notification>bg done</task-notification>',
      '',
      'Please summarize the diff.',
    ].join('\n');

    expect(sanitizeTranscriptText(raw)).toBe('/compact\n\nPlease summarize the diff.');
  });

  it('returns empty string when content only contains internal wrappers', () => {
    const raw = [
      '<system-reminder>Only internal reminder content</system-reminder>',
      '<ide_opened_file>Opened file</ide_opened_file>',
    ].join('\n');

    expect(sanitizeTranscriptText(raw)).toBe('');
  });

  it('preserves fenced code blocks and inline code spans untouched', () => {
    const raw = [
      '<USER_REQUEST>',
      'Explain `<USER_REQUEST>` and `<system-reminder>` tags.',
      '',
      '```xml',
      '<USER_REQUEST>',
      '  <system-reminder>keep me inside code block</system-reminder>',
      '  <ide_opened_file>/app/main.ts</ide_opened_file>',
      '</USER_REQUEST>',
      '```',
      '</USER_REQUEST>',
      '<ADDITIONAL_METADATA>strip this outside</ADDITIONAL_METADATA>',
    ].join('\n');

    expect(sanitizeTranscriptText(raw)).toBe(
      [
        'Explain `<USER_REQUEST>` and `<system-reminder>` tags.',
        '',
        '```xml',
        '<USER_REQUEST>',
        '  <system-reminder>keep me inside code block</system-reminder>',
        '  <ide_opened_file>/app/main.ts</ide_opened_file>',
        '</USER_REQUEST>',
        '```',
      ].join('\n'),
    );
  });

  it('collapses 3+ consecutive blank lines and cleans residual wrapper tags', () => {
    const raw = '<residual_wrapper></residual_wrapper>\nFirst line\n\n\n\n\nSecond line\n</residual_wrapper>';
    expect(sanitizeTranscriptText(raw)).toBe('First line\n\nSecond line');
  });
});
