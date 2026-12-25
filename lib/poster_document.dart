import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'netease_client.dart';
import 'font_library.dart';

enum LyricLayout {
  paginated('自动分页'),
  singlePage('单页多栏');

  const LyricLayout(this.label);
  final String label;
}

/// Layout is measured in PDF points, independent of the preview's screen size.
class PosterDocument {
  PosterDocument({
    required Track track,
    required this.layout,
    required String dimensions,
    required double titleSize,
    required double lyricSize,
    required this.background,
    required this.accent,
    required this.overlay,
    this.pageMargins,
    Map<PosterElement, Offset> elementOffsets = const {},
    this.backgroundImage,
    this.backgroundOffset = Offset.zero,
    this.backgroundScale = 1,
    List<PosterSticker> stickers = const [],
    this.showPageNumbers = true,
    this.useAlbumCover = false,
    this.fontFamily = defaultFontFamily,
    this.showTranslation = false,
    this.translationFontFamily = defaultFontFamily,
    this.translationSize = 14,
    this.maxLinesPerPage = 24,
    this.lyricLayout = LyricLayout.paginated,
    this.lyricColumns = 2,
    this.topWatermark,
    this.bottomWatermark = '词笺 · LYRIC POSTER',
    this.showTopWatermark = true,
    this.showBottomWatermark = true,
    this.showTopDecoration = true,
  }) : title = track.title,
       artist = track.artist,
       album = track.album,
       coverUrl = track.coverUrl,
       elementOffsets = Map.unmodifiable(elementOffsets),
       stickers = List.unmodifiable(
         stickers.map(
           (sticker) => PosterSticker(
             bytes: sticker.bytes,
             position: sticker.position,
             size: sticker.size,
             scale: sticker.scale,
             rotation: sticker.rotation,
           ),
         ),
       ),
       size = paperSize(dimensions) {
    final defaults = defaultPageMargins(size, layout);
    resolvedPageMargins = pageMargins ?? defaults;
    final margins = resolvedPageMargins;
    _hasCustomPageMargins = margins != defaults;
    _hasCustomVerticalMargins =
        margins.top != defaults.top || margins.bottom != defaults.bottom;
    if (!margins.isNonNegative ||
        !margins.horizontal.isFinite ||
        !margins.vertical.isFinite) {
      throw ArgumentError.value(margins, 'pageMargins', '页边距必须为非负有限值');
    }
    if (elementOffsets.values.any((offset) => !offset.isFinite)) {
      throw ArgumentError.value(elementOffsets, 'elementOffsets', '位置必须为有限值');
    }
    textWidth = size.width - margins.horizontal;
    final source = track.lyrics.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    lyrics = source.trim();
    hasTranslation =
        showTranslation &&
        lyrics.isNotEmpty &&
        track.translation.trim().isNotEmpty;
    final minWidth = isSinglePage
        ? 36.0
        : math.max(
            36.0,
            hasTranslation ? math.max(lyricSize, translationSize) : lyricSize,
          );
    if ((_hasCustomPageMargins || _manualLyrics) && lyricWidth < minWidth) {
      throw StateError('左右页边距过大，当前页面放不下歌词。');
    }
    titleStyle = TextStyle(
      inherit: false,
      fontFamily: fontFamily,
      fontFamilyFallback: chineseFontFallback,
      color: foreground,
      fontSize: titleSize,
      height: 1.15,
      fontWeight: FontWeight.w600,
    );
    artistStyle = TextStyle(
      inherit: false,
      fontFamily: fontFamily,
      fontFamilyFallback: chineseFontFallback,
      color: readableAccent,
      fontSize: 16,
      height: 1.3,
      fontWeight: FontWeight.w600,
    );
    lyricStyle = TextStyle(
      inherit: false,
      fontFamily: fontFamily,
      fontFamilyFallback: chineseFontFallback,
      color: foreground.withValues(alpha: .94),
      fontSize: lyricSize,
      height: 1.55,
    );
    translationStyle = TextStyle(
      inherit: false,
      fontFamily: translationFontFamily,
      fontFamilyFallback: chineseFontFallback,
      color: foreground.withValues(alpha: .7),
      fontSize: translationSize,
      height: 1.45,
    );
    final originalWatermarkTop = size.width * .075;
    _watermarkTop = math.max(
      0,
      originalWatermarkTop + (margins.top - defaults.top),
    );
    titleTop =
        (size.width * .16).clamp(36, size.height * .18) +
        (_watermarkTop - originalWatermarkTop);
    // Limit exceptionally long headings, reserving room for the lyrics.
    titleHeight = measure(
      title,
      titleStyle,
      textWidth,
    ).clamp(titleSize * 1.15, titleSize * 2.3);
    artistTop = titleTop + titleHeight + 10;
    artistHeight = measure(artist, artistStyle, textWidth).clamp(20.8, 41.6);
    lyricTop = artistTop + artistHeight + 28;
    _footerBottom = math.max(0, 36 + margins.bottom - defaults.bottom);
    lyricHeight = lyricHeightForPage(0);
    if (isSinglePage
        ? lyricHeight < 4 * 1.55
        : lyricHeight < lyricSize * 1.55 ||
              lyricHeightForPage(1) < lyricSize * 1.55) {
      throw StateError('标题和歌手信息过长，请缩短标题或减小标题字号。');
    }
    final content = lyrics.isEmpty ? '把喜欢的句子\n留在这一页' : lyrics;
    var translatedLines = const <String>[];
    if (hasTranslation) {
      // The stored translation is aligned before trimming the original. Skip
      // precisely the same leading empty lines to keep every pair together.
      final removedPrefix = source.substring(
        0,
        source.length - source.trimLeft().length,
      );
      final leadingLines = '\n'.allMatches(removedPrefix).length;
      translatedLines = track.translation
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n')
          .split('\n')
          .skip(leadingLines)
          .toList();
    }
    if (isSinglePage) {
      if (lyricColumns < 1) throw StateError('栏数必须为正整数。');
      pages = List.unmodifiable([content]);
      final lines = _lyricLines(content, translatedLines);
      if (hasTranslation) {
        _bilingualPages = [lines.expand((line) => line).toList()];
      }
      _singlePage = _fitSinglePage(lines);
    } else if (hasTranslation) {
      _bilingualPages = _paginateBilingual(
        _lyricLines(content, translatedLines),
      );
      pages = List.unmodifiable([
        for (final runs in _bilingualPages!)
          runs.where((run) => run.original).map((run) => run.text).join(),
      ]);
    } else {
      pages = paginate(
        content,
        style: lyricStyle,
        width: lyricWidth,
        firstPageHeight: lyricHeight,
        height: lyricHeightForPage(1),
        maxLines: maxLinesPerPage,
      );
    }
  }

  final String title, artist, album, coverUrl, layout;
  final Size size;
  final Color background, accent;
  final double overlay;

  /// The four user-selected margins in points. Null uses the paper defaults.
  final EdgeInsets? pageMargins;

  /// Offsets in paper points from each element's baseline layout position.
  /// An explicit zero marks a manual position as well.
  final Map<PosterElement, Offset> elementOffsets;
  late final EdgeInsets resolvedPageMargins;
  late final bool _hasCustomPageMargins;
  late final bool _hasCustomVerticalMargins;
  final Uint8List? backgroundImage;
  final Offset backgroundOffset;
  final double backgroundScale;
  final List<PosterSticker> stickers;
  final bool showPageNumbers, useAlbumCover;
  final String fontFamily;
  final bool showTranslation;
  final String translationFontFamily;
  final double translationSize;
  final int maxLinesPerPage;
  final LyricLayout lyricLayout;
  final int lyricColumns;
  int get effectiveColumns => _singlePage?.columns.length ?? 1;
  bool get isSinglePage => lyricLayout != LyricLayout.paginated;
  _SinglePage? _singlePage;
  double get lyricScale => _singlePage?.scale ?? 1;
  double get printedLyricSize => lyricStyle.fontSize! * lyricScale;
  double get printedTranslationSize => translationSize * lyricScale;

  /// Null retains the album-based default; an empty string hides the text.
  final String? topWatermark;
  final String bottomWatermark;
  final bool showTopWatermark, showBottomWatermark, showTopDecoration;
  String get resolvedTopWatermark =>
      topWatermark ?? 'LYRIC / ${album.toUpperCase()}';
  bool get hasBackgroundImage =>
      backgroundImage != null || (useAlbumCover && coverUrl.isNotEmpty);
  Color get foreground => background.computeLuminance() > .45
      ? const Color(0xFF202124)
      : Colors.white;
  Color get readableAccent {
    final fg = accent.computeLuminance();
    final bg = background.computeLuminance();
    final contrast = (fg > bg
        ? (fg + .05) / (bg + .05)
        : (bg + .05) / (fg + .05));
    return contrast >= 3 ? accent : Color.lerp(accent, foreground, .7)!;
  }

  double get continuationTop => resolvedPageMargins.top;
  double get horizontalMargin => resolvedPageMargins.left;
  bool get _manualLyrics => elementOffsets.containsKey(PosterElement.lyrics);
  Offset get _lyricOffset =>
      elementOffsets[PosterElement.lyrics] ?? Offset.zero;
  double get lyricLeft => math.max(0, horizontalMargin + _lyricOffset.dx);
  double get lyricWidth => math.min(textWidth, size.width - lyricLeft);
  double _baselineLyricTop(int page) => page == 0 ? lyricTop : continuationTop;
  double lyricTopForPage(int page) =>
      math.max(0, _baselineLyricTop(page) + _lyricOffset.dy);
  double lyricHeightForPage(int page) =>
      size.height - lyricTopForPage(page) - resolvedPageMargins.bottom;
  late final String lyrics;
  late final List<String> pages;
  late final bool hasTranslation;
  List<List<_LyricRun>>? _bilingualPages;
  late final double textWidth;
  late final double _watermarkTop, _footerBottom;
  late final double titleTop, titleHeight, artistTop, artistHeight;
  late final double lyricTop, lyricHeight;
  late final TextStyle titleStyle, artistStyle, lyricStyle, translationStyle;

  /// Used by both preview and export. A translation-only continuation may have
  /// an empty original entry in [pages], without repeating or losing any text.
  TextSpan pageTextSpan(int page) => hasTranslation
      ? _spanForRuns(_bilingualPages![page])
      : TextSpan(text: pages[page].trimRight(), style: lyricStyle);

  double textHeightForPage(int page) =>
      _singlePage?.size.height ??
      (hasTranslation
          ? _measureRuns(_bilingualPages![page])
          : measure(pages[page].trimRight(), lyricStyle, lyricWidth));

  TextSpan _spanForRuns(List<_LyricRun> runs) {
    var end = runs.length;
    while (end > 0 && runs[end - 1].text.trimRight().isEmpty) {
      end--;
    }
    return TextSpan(
      style: lyricStyle,
      children: [
        for (var index = 0; index < end; index++)
          TextSpan(
            text: index == end - 1
                ? runs[index].text.trimRight()
                : runs[index].text,
            style: runs[index].translated ? translationStyle : lyricStyle,
          ),
      ],
    );
  }

  double _measureRuns(List<_LyricRun> runs) {
    final painter = TextPainter(
      text: _spanForRuns(runs),
      textDirection: TextDirection.ltr,
      textAlign: textAlign,
      textScaler: TextScaler.noScaling,
      textHeightBehavior: const TextHeightBehavior(
        applyHeightToFirstAscent: false,
      ),
    )..layout(maxWidth: lyricWidth);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  // A source line and its translation form one indivisible column entry.
  List<List<_LyricRun>> _lyricLines(String content, List<String> translations) {
    final lines = content.split('\n');
    return List.generate(lines.length, (index) {
      final translated = index < translations.length ? translations[index] : '';
      return [
        _LyricRun(lines[index], original: true),
        if (translated.trim().isNotEmpty) ...[
          const _LyricRun('\n'),
          _LyricRun(translated, translated: true),
        ],
        if (index < lines.length - 1) const _LyricRun('\n', original: true),
      ];
    });
  }

  _SinglePage _fitSinglePage(List<List<_LyricRun>> lines) {
    // Split only before a non-empty group. Blank lines inside a column stay
    // visible, but a stanza break at the column boundary needs no extra gap.
    final entries = <int>[
      for (var i = 0; i < lines.length; i++)
        if (lines[i].any((run) => run.text.trim().isNotEmpty)) i,
    ];
    final count = math.min(lyricColumns, entries.length);
    final gap = math.min(18.0, lyricWidth * .1 / count);
    final columnWidth = (lyricWidth - gap * (count - 1)) / count;
    final full = pageTextSpan(0);

    // Lay out at the requested sizes in a proportionally wider box. Scaling
    // the result keeps both fonts in proportion even at very small sizes.
    _SinglePage? attempt(double scale) {
      final width = columnWidth / scale;
      final painter = TextPainter(
        text: full,
        textDirection: TextDirection.ltr,
        textAlign: textAlign,
        textScaler: TextScaler.noScaling,
        textHeightBehavior: _textHeightBehavior,
      )..layout(maxWidth: width);
      try {
        // Once no lines wrap, widening the column cannot save more lines.
        // Solve the scale directly instead of remeasuring the same layout.
        final wraps = painter.maxIntrinsicWidth > width;
        final metrics = painter.computeLineMetrics();
        if (wraps && metrics.any((line) => line.width > width + .01)) {
          return null;
        }
        double fit(double height) =>
            math.min(scale, (lyricHeight - 1) / height);
        if (count == 1) {
          final fitted = fit(painter.height);
          if (wraps && fitted < scale) return null;
          return _SinglePage([full], fitted, painter.size * fitted, width, gap);
        }
        // Accumulate actual wrapped heights, counting a translation and its
        // original as one unit even when they use different fonts.
        final heights = <double>[0];
        var metric = 0;
        for (final line in lines) {
          var bottom = heights.last;
          var paragraphs = line.any((run) => run.translated) ? 2 : 1;
          while (metric < metrics.length && paragraphs > 0) {
            final row = metrics[metric++];
            bottom += row.height;
            if (row.hardBreak) paragraphs--;
          }
          heights.add(bottom);
        }
        final columns = <TextSpan>[];
        var tallest = 0.0;
        var start = 0;
        for (var remaining = count; remaining > 0; remaining--) {
          final top = heights[entries[start]];
          final target = top + (heights.last - top) / remaining;
          final limit = entries.length - remaining + 1;
          var end = remaining == 1 ? limit : start + 1;
          while (end < limit) {
            final here = heights[entries[end - 1] + 1];
            final next = heights[entries[end] + 1];
            if (next - target > target - here) break;
            end++;
          }
          final span = _spanForRuns([
            for (var i = entries[start]; i <= entries[end - 1]; i++)
              ...lines[i],
          ]);
          // Each column starts its own paragraph with first-line spacing reset.
          tallest = math.max(tallest, _paragraphSize(span, width).height);
          columns.add(span);
          start = end;
        }
        final fitted = fit(tallest);
        if (wraps && fitted < scale) return null;
        return _SinglePage(
          columns,
          fitted,
          Size(lyricWidth, tallest * fitted),
          columnWidth / fitted,
          gap,
        );
      } finally {
        painter.dispose();
      }
    }

    final original = attempt(1);
    if (original != null) return original;
    var low = 0.0, high = 1.0;
    _SinglePage? best;
    for (var i = 0; i < 14; i++) {
      final scale = (low + high) / 2;
      final candidate = attempt(scale);
      if (candidate == null) {
        high = scale;
      } else {
        if (candidate.scale < scale) return candidate;
        low = scale;
        best = candidate;
      }
    }
    if (best == null) throw StateError('歌词过长，请增大纸张或减小页边距。');
    return best;
  }

  List<List<_LyricRun>> _paginateBilingual(List<List<_LyricRun>> lines) {
    final result = <List<_LyricRun>>[];
    var current = <_LyricRun>[];
    var lineCount = 0;
    double available() => lyricHeightForPage(result.length) - 1;
    bool fits(List<_LyricRun> runs) => _measureRuns(runs) <= available();
    void finishPage() {
      result.add(List.unmodifiable(current));
      current = [];
      lineCount = 0;
    }

    for (var remaining in lines) {
      if (current.isNotEmpty &&
          (lineCount >= maxLinesPerPage || !fits([...current, ...remaining]))) {
        finishPage();
      }
      while (!fits([...current, ...remaining])) {
        // Only split a pair if the pair cannot fit by itself. Prefixes retain
        // their source/style identity, including Unicode and original breaks.
        final bounds = <int>[0];
        var offset = 0;
        for (final rune in remaining.map((run) => run.text).join().runes) {
          offset += rune > 0xFFFF ? 2 : 1;
          bounds.add(offset);
        }
        var low = 1, high = bounds.length - 1, best = 0;
        while (low <= high) {
          final middle = (low + high) ~/ 2;
          final prefix = _splitRuns(remaining, bounds[middle]).$1;
          if (fits([...current, ...prefix])) {
            best = bounds[middle];
            low = middle + 1;
          } else {
            high = middle - 1;
          }
        }
        if (best == 0) {
          throw StateError('当前画布放不下歌词或译文，请减小字号或增大画布。');
        }
        final (prefix, rest) = _splitRuns(remaining, best);
        current.addAll(prefix);
        finishPage();
        remaining = rest;
      }
      current.addAll(remaining);
      lineCount++;
    }
    if (current.isNotEmpty) finishPage();
    return List.unmodifiable(result);
  }

  static (List<_LyricRun>, List<_LyricRun>) _splitRuns(
    List<_LyricRun> runs,
    int offset,
  ) {
    final prefix = <_LyricRun>[];
    final rest = <_LyricRun>[];
    for (final run in runs) {
      if (offset >= run.text.length) {
        prefix.add(run);
        offset -= run.text.length;
      } else {
        if (offset > 0) prefix.add(run.withText(run.text.substring(0, offset)));
        rest.add(run.withText(run.text.substring(offset)));
        offset = 0;
      }
    }
    return (prefix, rest);
  }

  TextAlign get textAlign =>
      layout == '左对齐' ? TextAlign.left : TextAlign.center;

  bool isElementVisible(PosterElement element, int page) => switch (element) {
    PosterElement.background => hasBackgroundImage,
    PosterElement.title => page == 0 && title.trim().isNotEmpty,
    PosterElement.artist => page == 0 && artist.trim().isNotEmpty,
    PosterElement.lyrics => true,
    PosterElement.topWatermark => page == 0 && _hasTopWatermark,
    PosterElement.bottomWatermark => _hasBottomWatermark,
    PosterElement.topDecoration => page == 0 && showTopDecoration,
    PosterElement.pageNumber => showPageNumbers,
    PosterElement.record => layout == '唱片',
    PosterElement.sticker => stickers.isNotEmpty,
  };

  bool get _hasTopWatermark =>
      showTopWatermark && resolvedTopWatermark.trim().isNotEmpty;
  bool get _hasBottomWatermark =>
      showBottomWatermark && bottomWatermark.trim().isNotEmpty;
  TextStyle get _frameStyle => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: chineseFontFallback,
    fontSize: 12,
    color: foreground,
  );
  TextStyle get _topWatermarkStyle => _frameStyle.copyWith(
    color: readableAccent.withValues(alpha: .8),
    letterSpacing: 1.3,
  );
  TextStyle get _bottomWatermarkStyle => _frameStyle.copyWith(
    color: foreground.withValues(alpha: .55),
    fontSize: 11,
  );
  TextStyle get _pageNumberStyle => _frameStyle.copyWith(color: readableAccent);
  String _pageNumberText(int page) => '${page + 1} / ${pages.length}';
  double get _topWatermarkWidth => textWidth - (showTopDecoration ? 24 : 0);
  double get _pageNumberWidth => math.max(0, textWidth - 12);
  Size _pageNumberSize(int page) => showPageNumbers
      ? _paragraphSize(
          TextSpan(text: _pageNumberText(page), style: _pageNumberStyle),
          _pageNumberWidth,
          maxLines: 1,
        )
      : Size.zero;
  double _bottomWatermarkWidth(int page) => math.max(
    0,
    textWidth - (showPageNumbers ? _pageNumberSize(page).width + 12 : 0),
  );
  Size get _topWatermarkSize => _hasTopWatermark
      ? _paragraphSize(
          TextSpan(text: resolvedTopWatermark, style: _topWatermarkStyle),
          _topWatermarkWidth,
          maxLines: 1,
        )
      : Size.zero;
  Size _bottomWatermarkSize(int page) => _hasBottomWatermark
      ? _paragraphSize(
          TextSpan(text: bottomWatermark, style: _bottomWatermarkStyle),
          _bottomWatermarkWidth(page),
          maxLines: 1,
        )
      : Size.zero;

  double _footerTop(int page, double height) {
    final rowHeight = math.max(
      _bottomWatermarkSize(page).height,
      _pageNumberSize(page).height,
    );
    return size.height - _footerBottom - (rowHeight + height) / 2;
  }

  /// Stable coordinates used to store edits independently of layout alignment.
  Offset elementBasePosition(PosterElement element, int page) {
    final margins = resolvedPageMargins;
    return switch (element) {
      PosterElement.title => Offset(margins.left, titleTop),
      PosterElement.artist => Offset(margins.left, artistTop),
      PosterElement.lyrics => Offset(margins.left, _baselineLyricTop(page)),
      PosterElement.topWatermark => Offset(
        margins.left,
        _watermarkTop +
            (showTopDecoration
                ? math.max(0, 24 - _topWatermarkSize.height) / 2
                : 0),
      ),
      PosterElement.topDecoration => Offset(
        size.width - margins.right - 24,
        _watermarkTop + math.max(0, _topWatermarkSize.height - 24) / 2,
      ),
      PosterElement.bottomWatermark => Offset(
        margins.left,
        _footerTop(page, _bottomWatermarkSize(page).height),
      ),
      PosterElement.pageNumber => Offset(
        size.width - margins.right - _pageNumberSize(page).width,
        _footerTop(page, _pageNumberSize(page).height),
      ),
      PosterElement.record => Offset(size.width * .64, size.width * .18),
      PosterElement.background => Offset(
        (1 - backgroundScale) * size.width / 2,
        (1 - backgroundScale) * size.height / 2,
      ),
      PosterElement.sticker => Offset.zero,
    };
  }

  /// The upper left of the drawn element in paper points. For a text block
  /// with centered lines this is the bounding box, not the first glyph.
  Offset elementPosition(PosterElement element, int page) {
    final baseline = elementBasePosition(element, page);
    if (element == PosterElement.background) return baseline + backgroundOffset;
    if (element == PosterElement.sticker) {
      return stickers.firstOrNull?.position ?? baseline;
    }
    final offset = elementOffsets[element];
    if (offset != null) {
      return element == PosterElement.lyrics
          ? Offset(lyricLeft, lyricTopForPage(page))
          : baseline + offset;
    }
    if (element == PosterElement.lyrics) {
      final box =
          _singlePage?.size ?? _paragraphSize(pageTextSpan(page), lyricWidth);
      final x = textAlign == TextAlign.center
          ? (lyricWidth - box.width) / 2
          : 0.0;
      final y = _hasCustomVerticalMargins
          ? 0.0
          : math.max(0, lyricHeightForPage(page) - box.height) / 2;
      return baseline + Offset(x, y);
    }
    if (textAlign == TextAlign.center &&
        (element == PosterElement.title || element == PosterElement.artist)) {
      final isTitle = element == PosterElement.title;
      final box = _paragraphSize(
        TextSpan(
          text: isTitle ? title : artist,
          style: isTitle ? titleStyle : artistStyle,
        ),
        textWidth,
        maxLines: 2,
      );
      return baseline + Offset((textWidth - box.width) / 2, 0);
    }
    return baseline;
  }

  static const _textHeightBehavior = TextHeightBehavior(
    applyHeightToFirstAscent: false,
  );

  static Size _paragraphSize(TextSpan span, double width, {int? maxLines}) {
    if (width <= 0) return Size.zero;
    final painter = TextPainter(
      text: span,
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
      textHeightBehavior: _textHeightBehavior,
      maxLines: maxLines,
      ellipsis: maxLines == null ? null : '…',
    )..layout(maxWidth: width);
    final size = painter.size;
    painter.dispose();
    return size;
  }

  static EdgeInsets defaultPageMargins(Size size, String layout) {
    final horizontal = size.width * (layout == '左对齐' ? .12 : .1);
    return EdgeInsets.fromLTRB(
      horizontal,
      (size.width * .1).clamp(30, 65),
      horizontal,
      85,
    );
  }

  static Size paperSize(String dimensions) => switch (dimensions) {
    'A5 竖版' => const Size(419.53, 595.28),
    'A5 横版' => const Size(595.28, 419.53),
    'A6 竖版' => const Size(297.64, 419.53),
    'A3 竖版' => const Size(841.89, 1190.55),
    'A3 横版' => const Size(1190.55, 841.89),
    'A4 横版' => const Size(841.89, 595.28),
    'Letter 竖版' => const Size(612, 792),
    'Letter 横版' => const Size(792, 612),
    '16:9 横版' => const Size(960, 540),
    '正方形' => const Size(595.28, 595.28),
    _ => const Size(595.28, 841.89),
  };

  static double measure(String text, TextStyle style, double width) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout(maxWidth: width);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  /// Find a fitting prefix using actual wrapped text height. Prefer stanza/line
  /// boundaries, but split a very long line if it alone spans multiple pages.
  /// Every source character is retained, including blank lines and repeats.
  static List<String> paginate(
    String text, {
    required TextStyle style,
    required double width,
    required double height,
    double? firstPageHeight,
    int? maxLines,
  }) {
    final pages = <String>[];
    var remaining = text;
    while (remaining.isNotEmpty) {
      final available = pages.isEmpty ? (firstPageHeight ?? height) : height;
      bool fits(String text) {
        final visible = text.trimRight();
        return (maxLines == null ||
                '\n'.allMatches(visible).length < maxLines) &&
            measure(visible, style, width) <= available - 1;
      }

      if (fits(remaining)) {
        pages.add(remaining);
        break;
      }
      final boundaries = <int>[0];
      var offset = 0;
      for (final rune in remaining.runes) {
        offset += rune > 0xFFFF ? 2 : 1;
        boundaries.add(offset);
      }
      var low = 1, high = boundaries.length - 1, best = 0;
      while (low <= high) {
        final middle = (low + high) ~/ 2;
        final prefix = remaining.substring(0, boundaries[middle]);
        if (fits(prefix)) {
          best = boundaries[middle];
          low = middle + 1;
        } else {
          high = middle - 1;
        }
      }
      if (best == 0) throw StateError('当前画布放不下歌词，请减小字号或增大画布。');
      final newline = remaining.lastIndexOf('\n', best - 1);
      if (newline > 0) best = newline + 1;
      pages.add(remaining.substring(0, best));
      remaining = remaining.substring(best);
    }
    return List.unmodifiable(pages.isEmpty ? [''] : pages);
  }
}

/// A fixed-size page used both by the scaled preview and the export capture.
class PosterPage extends StatelessWidget {
  const PosterPage({
    required this.document,
    required this.page,
    this.onElementTap,
    this.onElementDragUpdate,
    this.onBackgroundScaleStart,
    this.onBackgroundScaleUpdate,
    this.onStickerTap,
    this.onStickerScaleStart,
    this.onStickerScaleUpdate,
    super.key,
  });
  final PosterDocument document;
  final int page;
  final ValueChanged<PosterElement>? onElementTap;
  final void Function(PosterElement, DragUpdateDetails)? onElementDragUpdate;
  final VoidCallback? onBackgroundScaleStart;
  final ValueChanged<ScaleUpdateDetails>? onBackgroundScaleUpdate;
  final ValueChanged<int>? onStickerTap;
  final ValueChanged<int>? onStickerScaleStart;
  final void Function(int, ScaleUpdateDetails)? onStickerScaleUpdate;

  @override
  Widget build(BuildContext context) {
    final doc = document;
    return SizedBox.fromSize(
      size: doc.size,
      child: DefaultTextStyle(
        style: doc._frameStyle,
        textHeightBehavior: PosterDocument._textHeightBehavior,
        child: ClipRect(
          child: Stack(
            children: [
              Positioned.fill(child: ColoredBox(color: doc.background)),
              if (doc.hasBackgroundImage)
                Positioned.fill(
                  child: ClipRect(
                    child: Transform.translate(
                      offset: doc.backgroundOffset,
                      child: Transform.scale(
                        scale: doc.backgroundScale,
                        child: doc.backgroundImage != null
                            ? Image.memory(
                                doc.backgroundImage!,
                                fit: BoxFit.cover,
                              )
                            : Image.network(
                                doc.coverUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    const SizedBox.shrink(),
                              ),
                      ),
                    ),
                  ),
                ),
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: onElementTap == null
                      ? null
                      : () => onElementTap!(PosterElement.background),
                  onScaleStart:
                      !doc.hasBackgroundImage || onBackgroundScaleStart == null
                      ? null
                      : (_) => onBackgroundScaleStart!(),
                  onScaleUpdate: doc.hasBackgroundImage
                      ? onBackgroundScaleUpdate
                      : null,
                  child: ColoredBox(
                    color: doc.hasBackgroundImage
                        ? doc.background.withValues(alpha: doc.overlay)
                        : Colors.transparent,
                  ),
                ),
              ),
              if (doc.isElementVisible(PosterElement.record, page))
                _element(
                  PosterElement.record,
                  child: _record(doc.size.width * .54, doc.accent),
                ),
              if (doc.isElementVisible(PosterElement.topWatermark, page))
                _element(
                  PosterElement.topWatermark,
                  maxWidth:
                      doc.elementOffsets.containsKey(PosterElement.topWatermark)
                      ? doc.textWidth
                      : doc._topWatermarkWidth,
                  child: Text(
                    doc.resolvedTopWatermark,
                    key: const ValueKey('poster-top-watermark'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                    style: doc._topWatermarkStyle,
                  ),
                ),
              if (doc.isElementVisible(PosterElement.topDecoration, page))
                _element(
                  PosterElement.topDecoration,
                  child: Icon(
                    Icons.graphic_eq,
                    key: const ValueKey('poster-top-decoration'),
                    color: doc.readableAccent,
                    size: 24,
                  ),
                ),
              if (doc.isElementVisible(PosterElement.title, page))
                _element(
                  PosterElement.title,
                  maxWidth: doc.textWidth,
                  child: Text(
                    doc.title,
                    textAlign: doc.textAlign,
                    style: doc.titleStyle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                  ),
                ),
              if (doc.isElementVisible(PosterElement.artist, page))
                _element(
                  PosterElement.artist,
                  maxWidth: doc.textWidth,
                  child: Text(
                    doc.artist,
                    textAlign: doc.textAlign,
                    style: doc.artistStyle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                  ),
                ),
              _element(
                PosterElement.lyrics,
                maxWidth: doc.lyricWidth,
                child: doc._singlePage != null
                    ? _singlePageLyrics(doc._singlePage!)
                    : doc.hasTranslation
                    ? Text.rich(
                        doc.pageTextSpan(page),
                        key: const ValueKey('poster-lyrics'),
                        textAlign: doc.textAlign,
                        style: doc.lyricStyle,
                        textScaler: TextScaler.noScaling,
                      )
                    : Text(
                        doc.pages[page].trimRight(),
                        key: const ValueKey('poster-lyrics'),
                        textAlign: doc.textAlign,
                        style: doc.lyricStyle,
                        textScaler: TextScaler.noScaling,
                      ),
              ),
              for (var index = 0; index < doc.stickers.length; index++)
                _sticker(doc.stickers[index], index),
              if (doc.isElementVisible(PosterElement.bottomWatermark, page))
                _element(
                  PosterElement.bottomWatermark,
                  maxWidth:
                      doc.elementOffsets.containsKey(
                        PosterElement.bottomWatermark,
                      )
                      ? doc.textWidth
                      : doc._bottomWatermarkWidth(page),
                  child: Text(
                    doc.bottomWatermark,
                    key: const ValueKey('poster-bottom-watermark'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                    style: doc._bottomWatermarkStyle,
                  ),
                ),
              if (doc.isElementVisible(PosterElement.pageNumber, page))
                _element(
                  PosterElement.pageNumber,
                  maxWidth: doc._pageNumberWidth,
                  child: Text(
                    doc._pageNumberText(page),
                    key: const ValueKey('poster-page-number'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                    style: doc._pageNumberStyle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _singlePageLyrics(_SinglePage layout) {
    Widget column(int index) => Text.rich(
      layout.columns[index],
      key: ValueKey('poster-lyric-column-$index'),
      textAlign: document.textAlign,
      style: document.lyricStyle,
      textScaler: TextScaler.noScaling,
    );
    return SizedBox.fromSize(
      key: const ValueKey('poster-lyrics'),
      size: layout.size,
      child: FittedBox(
        alignment: Alignment.topLeft,
        child: layout.columns.length == 1
            ? ConstrainedBox(
                constraints: BoxConstraints(maxWidth: layout.columnWidth),
                child: column(0),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < layout.columns.length; i++) ...[
                    if (i > 0) SizedBox(width: layout.gap / layout.scale),
                    SizedBox(width: layout.columnWidth, child: column(i)),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _element(
    PosterElement element, {
    required Widget child,
    double? maxWidth,
  }) {
    final position = document.elementPosition(element, page);
    return Positioned(
      key: ValueKey('poster-element-${element.name}'),
      left: position.dx,
      top: position.dy,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onElementTap == null ? null : () => onElementTap!(element),
        onPanUpdate: onElementDragUpdate == null
            ? null
            : (details) => onElementDragUpdate!(element, details),
        child: maxWidth == null
            ? child
            : ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: child,
              ),
      ),
    );
  }

  Widget _sticker(PosterSticker sticker, int index) => Positioned(
    left: sticker.position.dx,
    top: sticker.position.dy,
    child: GestureDetector(
      onTap: onStickerTap != null
          ? () => onStickerTap!(index)
          : onElementTap == null
          ? null
          : () => onElementTap!(PosterElement.sticker),
      onScaleStart: onStickerScaleStart == null
          ? null
          : (_) => onStickerScaleStart!(index),
      onScaleUpdate: onStickerScaleUpdate == null
          ? null
          : (details) => onStickerScaleUpdate!(index, details),
      child: Transform.rotate(
        angle: sticker.rotation,
        child: Image.memory(
          sticker.bytes,
          width: sticker.size * sticker.scale,
          height: sticker.size * sticker.scale,
          fit: BoxFit.contain,
        ),
      ),
    ),
  );

  Widget _record(double size, Color color) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Colors.black87,
      border: Border.all(color: color.withValues(alpha: .35), width: 3),
    ),
    child: Center(
      child: Container(
        width: size * .23,
        height: size * .23,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          border: Border.all(color: Colors.white24, width: 2),
        ),
      ),
    ),
  );
}

class _SinglePage {
  const _SinglePage(
    this.columns,
    this.scale,
    this.size,
    this.columnWidth,
    this.gap,
  );

  final List<TextSpan> columns;
  final double scale, columnWidth, gap;
  final Size size;
}

class _LyricRun {
  const _LyricRun(this.text, {this.original = false, this.translated = false});

  final String text;
  final bool original, translated;

  _LyricRun withText(String value) =>
      _LyricRun(value, original: original, translated: translated);
}

enum PosterElement {
  background,
  title,
  artist,
  lyrics,
  sticker,
  topWatermark,
  bottomWatermark,
  topDecoration,
  pageNumber,
  record,
}

class PosterSticker {
  PosterSticker({
    required this.bytes,
    required this.position,
    this.size = 120,
    this.scale = 1,
    this.rotation = 0,
  });

  final Uint8List bytes;
  Offset position;
  double size;
  double scale;
  double rotation;
}
