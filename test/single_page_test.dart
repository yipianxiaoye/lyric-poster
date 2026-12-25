import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_poster/font_library.dart';
import 'package:lyric_poster/main.dart';
import 'package:lyric_poster/poster_document.dart';
import 'package:lyric_poster/poster_renderer.dart';

Track sample(String lyrics, [String translation = '']) => Track(
  id: '',
  title: '纸上花园',
  artist: '排版示例',
  album: 'GARDEN',
  coverUrl: '',
  lyrics: lyrics,
  translation: translation,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in {
      defaultFontFamily: 'assets/fonts/NotoSansSC.ttf',
      appFontFamily: 'assets/fonts/ChillRoundF.ttf',
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });

  test('不放大短句，不裁掉长行，切回分页恢复原设定', () {
    final controller = PosterController()
      ..selected = sample('风\n纸')
      ..maxLinesPerPage = 8;
    addTearDown(controller.dispose);
    expect(
      controller.setLyricLayout(LyricLayout.singlePage, columns: 1),
      isTrue,
    );
    expect(controller.document!.lyricScale, 1);
    final text = '风🌱' * 600;
    expect(controller.updateSelected(lyrics: text), isTrue);
    for (final paper in PosterController.paperSizes) {
      expect(controller.setDimensions(paper), isTrue);
      final doc = controller.document!;
      expect(doc.pages.single, text);
      final fitsAtFullSize =
          PosterDocument.measure(text, doc.lyricStyle, doc.lyricWidth) <=
          doc.lyricHeight - 1;
      expect(
        doc.printedLyricSize,
        fitsAtFullSize
            ? controller.lyricSize
            : inExclusiveRange(0, controller.lyricSize),
        reason: paper,
      );
      expect(doc.textHeightForPage(0), lessThanOrEqualTo(doc.lyricHeight));
      expect(doc.titleStyle.fontSize, controller.titleSize);
    }
    expect(controller.setDimensions('A6 竖版'), isTrue);
    expect(controller.setLyricLayout(LyricLayout.paginated), isTrue);
    expect(controller.lyricPageCount, greaterThan(1));
    expect(controller.document!.printedLyricSize, 15);
    expect(controller.maxLinesPerPage, 8);
  });

  test('双栏按剩余空间调整，拒绝无效的拖动和页边距', () {
    final controller = PosterController()
      ..selected = sample('示例\n' * 80)
      ..lyricLayout = LyricLayout.singlePage;
    addTearDown(controller.dispose);
    final before = controller.document!;
    const target = Offset(28, 400);
    expect(controller.setElementPosition(PosterElement.lyrics, target), isTrue);
    expect(
      controller.setElementPosition(
        PosterElement.lyrics,
        const Offset(28, 900),
      ),
      isFalse,
    );
    expect(
      controller.setPageMargins(const EdgeInsets.only(right: 700)),
      isFalse,
    );
    final after = controller.document!;
    expect(after.elementPosition(PosterElement.lyrics, 0), target);
    expect(after.printedLyricSize, lessThan(before.printedLyricSize));
    expect(
      after.textHeightForPage(0) + target.dy,
      lessThanOrEqualTo(after.size.height - controller.pageMargins.bottom),
    );
  });

  test('行数不足时保留所选栏数，补入歌词后重新分栏，空行和译文不单独占栏', () {
    final controller = PosterController()
      ..selected = sample('第一句\n\n\n第二句', '译文一\n\n\n译文二');
    addTearDown(controller.dispose);
    expect(
      controller.setLyricLayout(LyricLayout.singlePage, columns: 12),
      isTrue,
    );
    expect(controller.document!.effectiveColumns, 2);
    expect(
      controller.setLyricLayout(LyricLayout.singlePage, columns: 0),
      isFalse,
    );
    expect(controller.lyricColumns, 12);
    expect(controller.updateSelected(lyrics: '增加内容\n' * 24), isTrue);
    expect(controller.document!.effectiveColumns, 12);
    expect(controller.document!.pages, hasLength(1));
    expect(controller.updateSelected(lyrics: '只剩一行'), isTrue);
    expect(controller.document!.effectiveColumns, 1);
    expect(controller.document!.lyricScale, 1);
  });

  testWidgets('等高歌词分到五栏时各栏行数相差不超过一行', (tester) async {
    final controller = PosterController()
      ..selected = sample('短句\n' * 43)
      ..lyricLayout = LyricLayout.singlePage
      ..lyricColumns = 5;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: FittedBox(
          child: PosterPage(document: controller.document!, page: 0),
        ),
      ),
    );
    var total = 0;
    for (var i = 0; i < 5; i++) {
      final column = tester.widget<Text>(
        find.byKey(ValueKey('poster-lyric-column-$i')),
      );
      final length = column.textSpan!.toPlainText().split('\n').length;
      expect(length, inInclusiveRange(8, 9));
      total += length;
    }
    expect(total, 43);
  });

  for (final count in [1, 2, 3, 4, 7]) {
    testWidgets('单页 $count 栏中英对照保持顺序和字号比例，预览与导出像素相同', (tester) async {
      final originals = List.generate(
        32,
        (i) => i == 8
            ? ''
            : i % 5 == 0
            ? 'A longer line for testing the width of the printed page ($i)'
            : 'Garden notes · $i',
      );
      final translations = List.generate(
        32,
        (i) => i == 8
            ? ''
            : i % 5 == 0
            ? '第 $i 行较长，用于检查换行和栏间距'
            : '花园笔记 · $i',
      );
      final controller = PosterController()
        ..selected = sample(
          '\n${originals.join('\n')}',
          '\n${translations.join('\n')}',
        )
        ..dimensions = 'A5 竖版'
        ..lyricLayout = LyricLayout.singlePage
        ..lyricColumns = count
        ..maxLinesPerPage = 8;
      addTearDown(controller.dispose);
      final doc = controller.document!;
      expect(doc.pages.single, originals.join('\n'));
      expect(doc.lyricScale, inExclusiveRange(0, 1));
      expect(
        doc.printedTranslationSize / doc.printedLyricSize,
        closeTo(12 / 15, .001),
      );
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: key,
              child: PosterPage(document: doc, page: 0),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final page = tester.getRect(find.byKey(key));
      final columns = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.key.toString().contains('poster-lyric-column-'),
      );
      expect(columns, findsNWidgets(count));
      final texts = tester
          .widgetList<Text>(columns)
          .map((text) => text.textSpan!.toPlainText())
          .toList();
      expect(
        texts.join('\n').split('\n').where((line) => line.isNotEmpty),
        doc
            .pageTextSpan(0)
            .toPlainText()
            .split('\n')
            .where((line) => line.isNotEmpty),
      );
      for (final (i, original) in originals.indexed) {
        if (original.isEmpty) continue;
        expect(
          texts.where((text) => text.contains('$original\n${translations[i]}')),
          hasLength(1),
        );
      }
      Rect? previous;
      for (var i = 0; i < texts.length; i++) {
        final column = tester.getRect(columns.at(i));
        expect(
          column.left,
          greaterThanOrEqualTo(page.left + doc.lyricLeft - .01),
        );
        expect(
          column.right,
          lessThanOrEqualTo(page.right - doc.resolvedPageMargins.right + .01),
        );
        expect(column.top, greaterThanOrEqualTo(page.top + doc.lyricTop - .01));
        expect(
          column.bottom,
          lessThanOrEqualTo(page.bottom - doc.resolvedPageMargins.bottom + .01),
        );
        if (previous != null) {
          expect(column.left, greaterThan(previous.right));
          expect(column.top, closeTo(previous.top, .01));
          expect(column.height, closeTo(previous.height, count <= 2 ? 30 : 60));
        }
        previous = column;
      }
      await tester.runAsync(() async {
        final context = key.currentContext!;
        final preview =
            await (context.findRenderObject()! as RenderRepaintBoundary)
                .toImage();
        final png = await renderPosterPage(doc, 0, context: context, dpi: 72);
        final codec = await ui.instantiateImageCodec(png);
        final frame = await codec.getNextFrame();
        try {
          expect(
            (await frame.image.toByteData())!.buffer.asUint8List(),
            (await preview.toByteData())!.buffer.asUint8List(),
          );
          if (const bool.fromEnvironment('WRITE_PREVIEWS')) {
            await Directory('work/previews').create(recursive: true);
            await File('work/previews/columns-$count.png').writeAsBytes(
              await renderPosterPage(doc, 0, context: context, dpi: 144),
            );
          }
        } finally {
          preview.dispose();
          frame.image.dispose();
          codec.dispose();
        }
      });
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('手机排版工具输入和增减栏数，切换分页不丢设置', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = PosterController()
      ..selected = sample('示例\n' * 60)
      ..lyricPage = 1
      ..currentTab = 1;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: controller.appTheme,
        home: PosterWorkspace(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('排版与纸张'));
    await tester.pumpAndSettle();
    for (final layout in [
      LyricLayout.singlePage,
      LyricLayout.paginated,
      LyricLayout.singlePage,
    ]) {
      final chip = find.text(layout.label);
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(controller.lyricLayout, layout);
      expect(controller.lyricPage, 0);
      final paginated = layout == LyricLayout.paginated;
      expect(
        find.byKey(const ValueKey('max-lines-per-page')),
        paginated ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('实际打印字号'),
        paginated ? findsNothing : findsOneWidget,
      );
      final field = find.byKey(const ValueKey('lyric-column-count'));
      if (paginated) {
        expect(field, findsNothing);
        expect(controller.lyricColumns, 4);
      } else {
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(field).controller!.text,
          controller.lyricColumns.toString(),
        );
        await tester.enterText(field, '3');
        await tester.pumpAndSettle();
        expect(controller.lyricColumns, 3);
        for (final invalid in ['', '0', '-3', '2.5']) {
          await tester.enterText(field, invalid);
          await tester.pumpAndSettle();
          expect(controller.lyricColumns, 3);
          expect(find.text('请输入正整数'), findsOneWidget);
        }
        await tester.tap(find.byTooltip('减少一栏'));
        await tester.pumpAndSettle();
        expect(controller.lyricColumns, 2);
        expect(find.text('请输入正整数'), findsNothing);
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.byTooltip('增加一栏'));
          await tester.pumpAndSettle();
        }
        expect(controller.lyricColumns, 4);
        expect(tester.widget<TextField>(field).controller!.text, '4');
      }
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
