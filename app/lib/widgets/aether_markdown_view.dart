import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../services/link_launcher.dart';
import '../theme/aether_theme.dart';

/// Strips leaked harness XML/HTML metadata tags outside fenced and inline code.
String sanitizeAetherProse(String input) {
  if (input.isEmpty) return '';

  final out = StringBuffer();
  final len = input.length;
  var i = 0;

  while (i < len) {
    // Preserve fenced code blocks (``` ... ```) verbatim.
    if (_startsWithFenceAt(input, i)) {
      final closeFence = input.indexOf('\n```', i + 3);
      if (closeFence >= 0) {
        final end = closeFence + 4;
        out.write(input.substring(i, end));
        i = end;
        continue;
      }
      out.write(input.substring(i));
      break;
    }

    // Preserve inline code spans (`...`) verbatim.
    if (input.codeUnitAt(i) == 0x60 /* ` */) {
      final nextTick = input.indexOf('`', i + 1);
      if (nextTick > i && !input.substring(i + 1, nextTick).contains('\n')) {
        out.write(input.substring(i, nextTick + 1));
        i = nextTick + 1;
        continue;
      }
    }

    // Collect plain-text slice up to next backtick.
    final nextBacktick = input.indexOf('`', i);
    final end = nextBacktick < 0 ? len : nextBacktick;
    final plain = input.substring(i, end);
    out.write(_stripHarnessTagsFromPlain(plain));
    i = end;
  }

  return out
      .toString()
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

bool _startsWithFenceAt(String s, int index) {
  if (!s.startsWith('```', index)) return false;
  return index == 0 || s.codeUnitAt(index - 1) == 0x0A /* \n */;
}

final _metadataBlockRegex = RegExp(
  r'<(ADDITIONAL_METADATA|USER_SETTINGS_CHANGE|SYSTEM_MESSAGE|system-reminder|ide_opened_file|ide_selection|local-command-caveat)(?:\s[^>]*)?>[\s\S]*?<\/\1>',
  caseSensitive: false,
);

final _anyHarnessTagRegex = RegExp(
  r'<\/?(USER_REQUEST|ADDITIONAL_METADATA|USER_SETTINGS_CHANGE|SYSTEM_MESSAGE|system-reminder|ide_opened_file|ide_selection|local-command-caveat|local-command-stdout|command-message|command-args)(?:\s[^>]*)?>',
  caseSensitive: false,
);

String _stripHarnessTagsFromPlain(String text) {
  var cleaned = text.replaceAll(_metadataBlockRegex, '');
  cleaned = cleaned.replaceAll(_anyHarnessTagRegex, '');
  return cleaned;
}

/// Pure-Dart Markdown renderer tailored to Antigravity × Apple Liquid Glass.
class AetherMarkdownView extends StatelessWidget {
  const AetherMarkdownView({
    required this.data,
    this.baseStyle,
    super.key,
  });

  final String data;
  final TextStyle? baseStyle;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final bodyStyle = baseStyle ?? AetherTypography.bodyProse(p);
    final sanitized = sanitizeAetherProse(data);

    if (sanitized.isEmpty) {
      return const SizedBox.shrink();
    }

    final blocks = _parseBlocks(sanitized);
    if (blocks.isEmpty) {
      return Text(sanitized, style: bodyStyle);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) SizedBox(height: blocks[i] is _CodeBlock ? 10 : 9),
          _buildBlockWidget(context, p, bodyStyle, blocks[i]),
        ],
      ],
    );
  }

  Widget _buildBlockWidget(
    BuildContext context,
    AetherPalette p,
    TextStyle bodyStyle,
    _MdBlock block,
  ) {
    switch (block) {
      case _HeadingBlock(:final level, :final text):
        final size = switch (level) {
          1 => 20.0,
          2 => 17.5,
          3 => 15.5,
          _ => 14.5,
        };
        final style = TextStyle(
          fontFamily: AetherTypography.sansFamily,
          fontSize: size,
          fontWeight: FontWeight.w500,
          letterSpacing: size * -0.02,
          height: 1.28,
          color: p.textPrimary,
        );
        return _MarkdownRichText(text: text, style: style);

      case _CodeBlock(:final language, :final code):
        return _FencedCodeBlock(language: language, code: code);

      case _RuleBlock():
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(height: 1, color: p.divider),
        );

      case _BlockquoteBlock(:final lines):
        final quoteStyle = bodyStyle.copyWith(color: p.textMuted);
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 2,
                color: p.accent.withValues(alpha: 0.55),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _MarkdownRichText(
                  text: lines.join('\n'),
                  style: quoteStyle,
                ),
              ),
            ],
          ),
        );

      case _ListBlock(:final items):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: 5),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: items[i].markerWidth,
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: items[i].isOrdered ? 0 : 8,
                        right: 6,
                      ),
                      child: items[i].isOrdered
                          ? Text(
                              '${items[i].ordinal}.',
                              style: bodyStyle.copyWith(
                                color: p.textMuted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            )
                          : Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: p.textMuted,
                                ),
                              ),
                            ),
                    ),
                  ),
                  Expanded(
                    child: _MarkdownRichText(
                      text: items[i].text,
                      style: bodyStyle,
                    ),
                  ),
                ],
              ),
            ],
          ],
        );

      case _TableBlock(:final headers, :final rows):
        if (headers.isEmpty) return const SizedBox.shrink();
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 160),
            child: Container(
              decoration: BoxDecoration(
                color: p.codeContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.divider),
              ),
              clipBehavior: Clip.antiAlias,
              child: Table(
                defaultColumnWidth: const MinColumnWidth(
                  IntrinsicColumnWidth(),
                  FixedColumnWidth(240),
                ),
                border: TableBorder.symmetric(
                  inside: BorderSide(color: p.divider),
                ),
                children: [
                  TableRow(
                    decoration: BoxDecoration(
                      color: p.isDark
                          ? const Color(0x0DFFFFFF)
                          : const Color(0x080F172A),
                    ),
                    children: [
                      for (final cell in headers)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: _MarkdownRichText(
                            text: cell,
                            style: bodyStyle.copyWith(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                            softWrap: true,
                          ),
                        ),
                    ],
                  ),
                  for (final row in rows)
                    TableRow(
                      children: [
                        for (var c = 0; c < headers.length; c++)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: _MarkdownRichText(
                              text: c < row.length ? row[c] : '',
                              style: bodyStyle.copyWith(fontSize: 13.5),
                              softWrap: true,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        );

      case _ParagraphBlock(:final text):
        return _MarkdownRichText(text: text, style: bodyStyle);
    }
  }
}

class _FencedCodeBlock extends StatefulWidget {
  const _FencedCodeBlock({
    required this.language,
    required this.code,
  });

  final String language;
  final String code;

  @override
  State<_FencedCodeBlock> createState() => _FencedCodeBlockState();
}

class _FencedCodeBlockState extends State<_FencedCodeBlock> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    _resetTimer?.cancel();
    setState(() => _copied = true);
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: p.codeContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 10, 6),
            child: Row(
              children: [
                if (widget.language.isNotEmpty)
                  Text(
                    widget.language,
                    style: AetherTypography.code(
                      p,
                      size: 11.5,
                      color: p.textMuted,
                    ),
                  )
                else
                  const SizedBox.shrink(),
                const Spacer(),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _copyCode,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _copied ? LucideIcons.check : LucideIcons.copy,
                          size: 12.5,
                          color: _copied ? p.statusLive : p.textMuted,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _copied ? 'Copied' : 'Copy',
                          style: AetherTypography.metadata(
                            p,
                            size: 11.5,
                            weight: FontWeight.w500,
                            color: _copied ? p.statusLive : p.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(height: 1, color: p.divider),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Text(
              widget.code,
              style: AetherTypography.code(p, size: 12.5).copyWith(height: 1.55),
            ),
          ),
        ],
      ),
    );
  }
}

sealed class _MdBlock {
  const _MdBlock();
}

class _HeadingBlock extends _MdBlock {
  const _HeadingBlock({required this.level, required this.text});
  final int level;
  final String text;
}

class _CodeBlock extends _MdBlock {
  const _CodeBlock({required this.language, required this.code});
  final String language;
  final String code;
}

class _RuleBlock extends _MdBlock {
  const _RuleBlock();
}

class _BlockquoteBlock extends _MdBlock {
  const _BlockquoteBlock({required this.lines});
  final List<String> lines;
}

class _ListItem {
  const _ListItem({
    required this.isOrdered,
    required this.ordinal,
    required this.text,
  });

  final bool isOrdered;
  final int ordinal;
  final String text;

  double get markerWidth => isOrdered ? 24.0 : 16.0;
}

class _ListBlock extends _MdBlock {
  const _ListBlock({required this.items});
  final List<_ListItem> items;
}

class _TableBlock extends _MdBlock {
  const _TableBlock({required this.headers, required this.rows});
  final List<String> headers;
  final List<List<String>> rows;
}

class _ParagraphBlock extends _MdBlock {
  const _ParagraphBlock({required this.text});
  final String text;
}

final _headingRegex = RegExp(r'^(#{1,4})\s+(.+)$');
final _ruleRegex = RegExp(r'^(\s*)(---+|___+|\*\*\*+)\s*$');
final _bulletRegex = RegExp(r'^\s*[-*•]\s+(.+)$');
final _orderedRegex = RegExp(r'^\s*(\d+)\.\s+(.+)$');
final _tableSepRegex = RegExp(r'^\s*\|?(\s*:?-{2,}:?\s*\|)+\s*:?-{2,}:?\s*\|?\s*$');

List<_MdBlock> _parseBlocks(String source) {
  final lines = source.split('\n');
  final blocks = <_MdBlock>[];
  var i = 0;

  while (i < lines.length) {
    final line = lines[i];
    final trimmed = line.trim();

    if (trimmed.isEmpty) {
      i++;
      continue;
    }

    // Fenced code block
    if (trimmed.startsWith('```')) {
      final lang = trimmed.substring(3).trim();
      final codeLines = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        codeLines.add(lines[i]);
        i++;
      }
      if (i < lines.length) i++; // skip closing fence
      blocks.add(_CodeBlock(language: lang, code: codeLines.join('\n')));
      continue;
    }

    // Horizontal rule
    if (_ruleRegex.hasMatch(line)) {
      blocks.add(const _RuleBlock());
      i++;
      continue;
    }

    // Heading
    final headingMatch = _headingRegex.firstMatch(trimmed);
    if (headingMatch != null) {
      blocks.add(
        _HeadingBlock(
          level: headingMatch.group(1)!.length,
          text: headingMatch.group(2)!.trim(),
        ),
      );
      i++;
      continue;
    }

    // Table
    if (trimmed.contains('|') &&
        i + 1 < lines.length &&
        _tableSepRegex.hasMatch(lines[i + 1])) {
      final headers = _splitTableRow(trimmed);
      i += 2; // skip header & separator
      final rows = <List<String>>[];
      while (i < lines.length &&
          lines[i].trim().isNotEmpty &&
          lines[i].contains('|')) {
        rows.add(_splitTableRow(lines[i].trim()));
        i++;
      }
      blocks.add(_TableBlock(headers: headers, rows: rows));
      continue;
    }

    // Blockquote
    if (trimmed.startsWith('>')) {
      final quoteLines = <String>[];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        final raw = lines[i].trim();
        quoteLines.add(raw.replaceFirst(RegExp(r'^>\s?'), ''));
        i++;
      }
      blocks.add(_BlockquoteBlock(lines: quoteLines));
      continue;
    }

    // Bullet or numbered list
    if (_bulletRegex.hasMatch(line) || _orderedRegex.hasMatch(line)) {
      final items = <_ListItem>[];
      while (i < lines.length) {
        final cur = lines[i];
        final b = _bulletRegex.firstMatch(cur);
        if (b != null) {
          items.add(
            _ListItem(isOrdered: false, ordinal: 0, text: b.group(1)!.trim()),
          );
          i++;
          continue;
        }
        final o = _orderedRegex.firstMatch(cur);
        if (o != null) {
          items.add(
            _ListItem(
              isOrdered: true,
              ordinal: int.tryParse(o.group(1)!) ?? (items.length + 1),
              text: o.group(2)!.trim(),
            ),
          );
          i++;
          continue;
        }
        break;
      }
      blocks.add(_ListBlock(items: items));
      continue;
    }

    // Paragraph: collect contiguous normal lines
    final paraLines = <String>[];
    while (i < lines.length) {
      final cur = lines[i];
      final curTrim = cur.trim();
      if (curTrim.isEmpty ||
          curTrim.startsWith('```') ||
          _ruleRegex.hasMatch(cur) ||
          _headingRegex.hasMatch(curTrim) ||
          curTrim.startsWith('>') ||
          _bulletRegex.hasMatch(cur) ||
          _orderedRegex.hasMatch(cur) ||
          (curTrim.contains('|') &&
              i + 1 < lines.length &&
              _tableSepRegex.hasMatch(lines[i + 1]))) {
        break;
      }
      paraLines.add(cur);
      i++;
    }
    if (paraLines.isNotEmpty) {
      blocks.add(_ParagraphBlock(text: paraLines.join('\n')));
    }
  }

  return blocks;
}

List<String> _splitTableRow(String row) {
  var s = row.trim();
  if (s.startsWith('|')) s = s.substring(1);
  if (s.endsWith('|')) s = s.substring(0, s.length - 1);
  return s.split('|').map((c) => c.trim()).toList(growable: false);
}

class _MarkdownRichText extends StatefulWidget {
  const _MarkdownRichText({
    required this.text,
    required this.style,
    this.softWrap = true,
  });

  final String text;
  final TextStyle style;
  final bool softWrap;

  @override
  State<_MarkdownRichText> createState() => _MarkdownRichTextState();
}

class _MarkdownRichTextState extends State<_MarkdownRichText> {
  final List<TapGestureRecognizer> _recognizers = [];
  List<InlineSpan> _spans = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rebuildSpans();
  }

  @override
  void didUpdateWidget(covariant _MarkdownRichText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _rebuildSpans();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  void _rebuildSpans() {
    _disposeRecognizers();
    _spans = _parseInlineSpans(
      widget.text,
      widget.style,
      context.aether,
      _recognizers,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: _spans),
      softWrap: widget.softWrap,
    );
  }
}

final _inlineTokenRegex = RegExp(
  r'`([^`\n]+)`'
  r'|\[([^\]\n]+)\]\(([^)\s]+)\)'
  r'|(https?://[^\s<>()]+)'
  r'|\*\*([^*\n]+)\*\*'
  r'|__([^_\n]+)__'
  r'|~~([^~\n]+)~~'
  r'|\*([^*\n]+)\*'
  r'|(?<![\w])_([^_\n]+)_(?![\w])',
);

enum _LinkKind { ticket, pullRequest, commit, web }

_LinkKind _classifyLink(String url) {
  final lower = url.toLowerCase();
  if (lower.contains('atlassian.net/browse/') ||
      lower.contains('/jira/') ||
      lower.contains('linear.app/') ||
      lower.contains('/issues/')) {
    return _LinkKind.ticket;
  }
  if (lower.contains('/pull/') ||
      lower.contains('/pulls/') ||
      lower.contains('/merge_requests/')) {
    return _LinkKind.pullRequest;
  }
  if (lower.contains('/commit/')) {
    return _LinkKind.commit;
  }
  return _LinkKind.web;
}

final _jiraBrowseKeyRegex = RegExp(r'/browse/([A-Za-z][A-Za-z0-9]+-\d+)');
final _linearIssueKeyRegex = RegExp(
  r'linear\.app/[^/]+/issue/([A-Za-z0-9]+-\d+)',
  caseSensitive: false,
);
final _issueNumRegex = RegExp(r'/issues/(\d+)');
final _prNumRegex = RegExp(r'/pull(?:s)?/(\d+)');
final _mrNumRegex = RegExp(r'/merge_requests/(\d+)');
final _commitShaRegex = RegExp(r'/commit/([0-9a-fA-F]{7,40})');

String _shortenUrlLabel(String url) {
  final withoutScheme = url.replaceFirst(RegExp(r'^https?://'), '');
  return withoutScheme.endsWith('/')
      ? withoutScheme.substring(0, withoutScheme.length - 1)
      : withoutScheme;
}

String _semanticLinkLabel(String url, _LinkKind kind) {
  switch (kind) {
    case _LinkKind.ticket:
      final jira = _jiraBrowseKeyRegex.firstMatch(url);
      if (jira != null) return jira.group(1)!.toUpperCase();
      final linear = _linearIssueKeyRegex.firstMatch(url);
      if (linear != null) return linear.group(1)!.toUpperCase();
      final issue = _issueNumRegex.firstMatch(url);
      if (issue != null) return '#${issue.group(1)}';
      return _shortenUrlLabel(url);

    case _LinkKind.pullRequest:
      final pr = _prNumRegex.firstMatch(url);
      if (pr != null) return 'PR #${pr.group(1)}';
      final mr = _mrNumRegex.firstMatch(url);
      if (mr != null) return 'MR !${mr.group(1)}';
      return _shortenUrlLabel(url);

    case _LinkKind.commit:
      final sha = _commitShaRegex.firstMatch(url);
      if (sha != null) return sha.group(1)!.substring(0, 7);
      return _shortenUrlLabel(url);

    case _LinkKind.web:
      return url;
  }
}

String _trimTrailingUrlPunctuation(String rawUrl) {
  var end = rawUrl.length;
  while (end > 0) {
    final ch = rawUrl[end - 1];
    if (ch == '.' || ch == ',' || ch == ')' || ch == ';' || ch == ':') {
      end--;
    } else {
      break;
    }
  }
  return rawUrl.substring(0, end);
}

List<InlineSpan> _parseInlineSpans(
  String text,
  TextStyle baseStyle,
  AetherPalette p,
  List<TapGestureRecognizer> recognizers,
) {
  final spans = <InlineSpan>[];
  var cursor = 0;

  for (final match in _inlineTokenRegex.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(
        TextSpan(text: text.substring(cursor, match.start), style: baseStyle),
      );
    }

    final inlineCode = match.group(1);
    final linkLabel = match.group(2);
    final linkUrl = match.group(3);
    final bareUrlRaw = match.group(4);
    final boldStar = match.group(5);
    final boldUnder = match.group(6);
    final strike = match.group(7);
    final italicStar = match.group(8);
    final italicUnder = match.group(9);

    var matchEnd = match.end;

    if (inlineCode != null) {
      spans.add(
        TextSpan(
          text: ' $inlineCode ',
          style: AetherTypography.code(p, size: (baseStyle.fontSize ?? 15) * 0.9)
              .copyWith(
                backgroundColor: p.codeContainer,
                color: p.codeText,
              ),
        ),
      );
    } else if ((linkLabel != null && linkUrl != null) || bareUrlRaw != null) {
      final url = linkUrl ?? _trimTrailingUrlPunctuation(bareUrlRaw!);
      if (bareUrlRaw != null) {
        matchEnd = match.start + url.length;
      }
      final kind = _classifyLink(url);
      final displayLabel = linkLabel ?? _semanticLinkLabel(url, kind);

      if (kind == _LinkKind.web) {
        final recognizer = TapGestureRecognizer()
          ..onTap = () => AetherLinkLauncher.open(url);
        recognizers.add(recognizer);
        spans.add(
          TextSpan(
            text: displayLabel,
            recognizer: recognizer,
            style: baseStyle.copyWith(
              color: p.accent,
              decoration: TextDecoration.underline,
              decorationColor: p.accent.withValues(alpha: 0.45),
            ),
          ),
        );
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => AetherLinkLauncher.open(url),
              child: Padding(
                padding: const EdgeInsets.only(left: 2.5, right: 1),
                child: Icon(
                  LucideIcons.externalLink,
                  size: 11.5,
                  color: p.accent,
                ),
              ),
            ),
          ),
        );
      } else {
        final icon = switch (kind) {
          _LinkKind.ticket => LucideIcons.ticket,
          _LinkKind.pullRequest => LucideIcons.gitPullRequest,
          _LinkKind.commit => LucideIcons.gitCommitHorizontal,
          _LinkKind.web => LucideIcons.externalLink,
        };
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => AetherLinkLauncher.open(url),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 2),
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: p.isDark ? 0.14 : 0.10),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: p.accent.withValues(alpha: p.isDark ? 0.28 : 0.24),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 13, color: p.accent),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        displayLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: baseStyle.copyWith(
                          fontSize: (baseStyle.fontSize ?? 15) * 0.88,
                          fontWeight: FontWeight.w500,
                          height: 1.25,
                          color: p.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
    } else if (boldStar != null || boldUnder != null) {
      spans.add(
        TextSpan(
          text: boldStar ?? boldUnder,
          style: baseStyle.copyWith(fontWeight: FontWeight.w600),
        ),
      );
    } else if (strike != null) {
      spans.add(
        TextSpan(
          text: strike,
          style: baseStyle.copyWith(decoration: TextDecoration.lineThrough),
        ),
      );
    } else if (italicStar != null || italicUnder != null) {
      spans.add(
        TextSpan(
          text: italicStar ?? italicUnder,
          style: baseStyle.copyWith(fontStyle: FontStyle.italic),
        ),
      );
    }

    cursor = matchEnd;
  }

  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor), style: baseStyle));
  }

  return spans.isEmpty ? [TextSpan(text: text, style: baseStyle)] : spans;
}
