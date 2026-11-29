import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_poster/history_storage.dart';
import 'package:lyric_poster/history_store.dart';
import 'package:lyric_poster/main.dart';
import 'package:lyric_poster/poster_document.dart';
import 'package:lyric_poster/poster_renderer.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryStorage implements HistoryStorage {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> remove(String key) async => _values.remove(key);
}

Track _track({String lyrics = 'A line of lyrics', String translation = ''}) =>
    Track(
      id: '',
      title: 'Song',
      artist: 'Singer',
      album: 'Album',
      coverUrl: '',
      lyrics: lyrics,
      translation: translation,
    );

PosterDocument _document({
  Track? track,
  String layout = '左对齐',
  EdgeInsets? margins,
  Map<PosterElement, Offset> offsets = const {},
}) => PosterDocument(
  track: track ?? _track(),
  layout: layout,
  dimensions: 'A5 竖版',
  titleSize: 26,
  lyricSize: 16,
  background: Colors.white,
  accent: Colors.indigo,
  overlay: 0,
  showTranslation: true,
  maxLinesPerPage: 40,
  pageMargins: margins,
  elementOffsets: offsets,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('页边距为零时，歌词能放到纸张的左上角并使用完整页面', (tester) async {
    final baseline = _document(margins: EdgeInsets.zero);
    final firstPageAnchor = baseline.elementBasePosition(
      PosterElement.lyrics,
      0,
    );
    final doc = _document(
      margins: EdgeInsets.zero,
      offsets: {PosterElement.lyrics: -firstPageAnchor},
    );
    expect(baseline.textWidth, baseline.size.width);
    expect(baseline.lyricHeightForPage(1), baseline.size.height);
    expect(doc.lyricHeightForPage(0), doc.size.height);
    expect(doc.elementPosition(PosterElement.lyrics, 0), Offset.zero);

    final paperKey = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: paperKey,
            child: PosterPage(document: doc, page: 0),
          ),
        ),
      ),
    );
    final paper = tester.getTopLeft(find.byKey(paperKey));
    final lyrics = tester.getTopLeft(
      find.byKey(const ValueKey('poster-lyrics')),
    );
    expect(lyrics.dx, closeTo(paper.dx, .001));
    expect(lyrics.dy, closeTo(paper.dy, .001));

    await tester.runAsync(() async {
      final context = paperKey.currentContext!;
      final boundary = context.findRenderObject()! as RenderRepaintBoundary;
      final preview = await boundary.toImage();
      final png = await renderPosterPage(doc, 0, context: context, dpi: 72);
      final codec = await ui.instantiateImageCodec(png);
      final frame = await codec.getNextFrame();
      try {
        expect(frame.image.width, preview.width);
        expect(frame.image.height, preview.height);
        final previewPixels = await preview.toByteData();
        final exportPixels = await frame.image.toByteData();
        expect(
          exportPixels!.buffer.asUint8List(),
          previewPixels!.buffer.asUint8List(),
        );
      } finally {
        preview.dispose();
        frame.image.dispose();
        codec.dispose();
      }
    });
  });

  test('标题、歌手、上下水印、页码与装饰可分别定位，且不推动歌词', () {
    final baseline = _document(layout: '唱片');
    const moves = {
      PosterElement.title: Offset(17, 33),
      PosterElement.artist: Offset(21, -15),
      PosterElement.topWatermark: Offset(31, 12),
      PosterElement.bottomWatermark: Offset(19, -63),
      PosterElement.pageNumber: Offset(-61, -29),
      PosterElement.topDecoration: Offset(-36, 40),
      PosterElement.record: Offset(-53, 37),
    };
    final moved = _document(
      layout: '唱片',
      offsets: {
        for (final entry in moves.entries)
          entry.key:
              baseline.elementPosition(entry.key, 0) +
              entry.value -
              baseline.elementBasePosition(entry.key, 0),
      },
    );
    for (final entry in moves.entries) {
      final previous = baseline.elementPosition(entry.key, 0);
      final current = moved.elementPosition(entry.key, 0);
      expect(
        current.dx,
        closeTo(previous.dx + entry.value.dx, .001),
        reason: entry.key.name,
      );
      expect(
        current.dy,
        closeTo(previous.dy + entry.value.dy, .001),
        reason: entry.key.name,
      );
    }
    expect(
      moved.elementPosition(PosterElement.lyrics, 0),
      baseline.elementPosition(PosterElement.lyrics, 0),
    );
    expect(moved.pages, baseline.pages);
  });

  test('移动歌词后根据剩余空间重新分页并保留全部原文与译文', () {
    final lines = [for (var i = 1; i <= 45; i++) 'Line $i'];
    final translations = [for (var i = 1; i <= 45; i++) '译文 $i'];
    final track = _track(
      lyrics: lines.join('\n'),
      translation: translations.join('\n'),
    );
    final baseline = _document(track: track);
    final moved = _document(
      track: track,
      offsets: {PosterElement.lyrics: const Offset(12, 170)},
    );

    expect(moved.pages.length, greaterThan(baseline.pages.length));
    expect(moved.pages.join(), track.lyrics);
    final output = [
      for (var page = 0; page < moved.pages.length; page++)
        ...moved.pageTextSpan(page).toPlainText().trimRight().split('\n'),
    ];
    expect(output, [
      for (var i = 0; i < lines.length; i++) ...[lines[i], translations[i]],
    ]);
    for (var page = 0; page < moved.pages.length; page++) {
      expect(
        moved.textHeightForPage(page),
        lessThanOrEqualTo(moved.lyricHeightForPage(page)),
      );
    }
  });

  test('过低的歌词位置不会覆盖上一次有效位置', () {
    final controller = PosterController()..selected = _track();
    addTearDown(controller.dispose);
    const allowed = Offset(30, 120);
    expect(
      controller.setElementPosition(PosterElement.lyrics, allowed),
      isTrue,
    );
    expect(
      controller.setElementPosition(
        PosterElement.lyrics,
        Offset(30, controller.document!.size.height - 1),
      ),
      isFalse,
    );
    final position = controller.elementPosition(PosterElement.lyrics);
    expect(position.dx, closeTo(allowed.dx, .001));
    expect(position.dy, closeTo(allowed.dy, .001));
  });

  testWidgets('在缩放的海报预览中直接拖动标题，其他元素位置保持独立', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = PosterController()
      ..selected = _track()
      ..layout = '左对齐'
      ..currentTab = 1;
    addTearDown(controller.dispose);
    final previousTitle = controller.elementPosition(PosterElement.title);
    final previousArtist = controller.elementPosition(PosterElement.artist);
    await tester.pumpWidget(
      MaterialApp(
        theme: controller.appTheme,
        home: PosterWorkspace(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    final title = find.descendant(
      of: find.byType(PosterPage),
      matching: find.text('Song'),
    );
    expect(title, findsOneWidget);
    final gesture = await tester.startGesture(tester.getCenter(title));
    await gesture.moveBy(const Offset(30, 20));
    await tester.pump();
    final scale =
        tester.getRect(find.byType(PosterPage)).width /
        controller.document!.size.width;
    expect(scale, lessThan(1));
    final start = controller.elementPosition(PosterElement.title);
    const displayDelta = Offset(28, 16);
    await gesture.moveBy(displayDelta);
    await gesture.up();
    await tester.pumpAndSettle();

    final movedTitle = controller.elementPosition(PosterElement.title);
    expect(movedTitle.dx, greaterThan(previousTitle.dx + 10));
    expect(movedTitle.dy, greaterThan(previousTitle.dy + 5));
    expect(movedTitle.dx - start.dx, closeTo(displayDelta.dx / scale, .001));
    expect(movedTitle.dy - start.dy, closeTo(displayDelta.dy / scale, .001));
    expect(controller.elementPosition(PosterElement.artist), previousArtist);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('草稿保留独立的文字、背景及每张贴纸位置，可仅恢复其中一项', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = _MemoryStorage();
    final original = PosterController(history: HistoryStore(storage: storage));
    final restored = PosterController(history: HistoryStore(storage: storage));
    addTearDown(original.dispose);
    addTearDown(restored.dispose);
    await original.loadPreferences();
    await original.addManualTrack();
    original.setBackgroundImage(Uint8List.fromList([1, 2, 3]), 'cover.png');
    original.addSticker(Uint8List.fromList([4, 5, 6]));
    original.addSticker(Uint8List.fromList([7, 8, 9]));

    const positions = {
      (PosterElement.title, null): Offset(21, 60),
      (PosterElement.bottomWatermark, null): Offset(34, 322),
      (PosterElement.background, null): Offset(14, -32),
      (PosterElement.sticker, 0): Offset(38, 72),
      (PosterElement.sticker, 1): Offset(102, 141),
    };
    final originalTitle = original.elementPosition(PosterElement.title);
    for (final MapEntry(key: (element, index), :value) in positions.entries) {
      expect(
        original.setElementPosition(element, value, stickerIndex: index),
        isTrue,
      );
    }
    await original.saveDraft();

    await restored.loadPreferences();
    await restored.openDraft(restored.history.drafts.single);
    for (final MapEntry(key: (element, index), :value) in positions.entries) {
      final position = restored.elementPosition(element, stickerIndex: index);
      expect(position.dx, closeTo(value.dx, .001), reason: element.name);
      expect(position.dy, closeTo(value.dy, .001), reason: element.name);
    }
    restored.resetElementPosition(PosterElement.title);
    expect(restored.elementPosition(PosterElement.title), originalTitle);
    expect(
      restored.elementPosition(PosterElement.sticker, stickerIndex: 0),
      const Offset(38, 72),
    );
    expect(
      restored.elementPosition(PosterElement.sticker, stickerIndex: 1),
      const Offset(102, 141),
    );
  });
}
