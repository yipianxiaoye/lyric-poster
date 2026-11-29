import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'editor_fields.dart';

/// Controls an element's anchor in paper points, displayed in millimetres.
class ElementPositionTools extends StatefulWidget {
  const ElementPositionTools({
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
    required this.position,
    required this.paperSize,
    required this.onPositionChanged,
    required this.onReset,
    this.positionBounds,
    this.enabled = true,
    super.key,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Offset position;
  final Size paperSize;
  final bool Function(Offset) onPositionChanged;
  final VoidCallback onReset;
  final Rect? positionBounds;
  final bool enabled;

  @override
  State<ElementPositionTools> createState() => _ElementPositionToolsState();
}

class _ElementPositionToolsState extends State<ElementPositionTools> {
  static const _pointsPerMillimeter = 72 / 25.4;
  static const _fitError = '此位置的剩余空间不足';
  bool _sliderRejected = false;
  int _resetRevision = 0;

  @override
  void didUpdateWidget(ElementPositionTools oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex ||
        oldWidget.position != widget.position) {
      _sliderRejected = false;
    }
  }

  bool _changePosition(Offset requested, {bool fromSlider = false}) {
    final accepted = widget.onPositionChanged(requested);
    final rejected = fromSlider && !accepted;
    if (_sliderRejected != rejected) {
      setState(() => _sliderRejected = rejected);
    }
    return accepted;
  }

  Widget _axis({
    required String axis,
    required String label,
    required double value,
    required double min,
    required double max,
    required Offset Function(double) at,
  }) {
    final sliderMin = math.min(min, value);
    final sliderMax = math.max(max, value);
    final millimeters = value / _pointsPerMillimeter;
    String format(double points) =>
        '$label ${formatPoints(points / _pointsPerMillimeter)} 毫米';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Slider(
            key: ValueKey('element-position-$axis-slider'),
            min: sliderMin,
            max: sliderMax,
            value: value,
            label: format(value),
            semanticFormatterCallback: format,
            onChanged: widget.enabled
                ? (points) => _changePosition(at(points), fromSlider: true)
                : null,
          ),
        ),
        SizedBox(
          width: 112,
          child: PrintValueField(
            key: ValueKey('element-position-$axis-input'),
            label: label,
            unit: 'mm',
            value: millimeters,
            min: sliderMin / _pointsPerMillimeter,
            max: sliderMax / _pointsPerMillimeter,
            fitError: _fitError,
            enabled: widget.enabled,
            showRange: false,
            onChanged: (mm) => _changePosition(at(mm * _pointsPerMillimeter)),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.labels.isEmpty) return const SizedBox.shrink();
    final selectedIndex = widget.selectedIndex.clamp(
      0,
      widget.labels.length - 1,
    );
    final selectedLabel = widget.labels[selectedIndex];
    final theme = Theme.of(context);
    final bounds =
        widget.positionBounds ??
        Rect.fromLTRB(
          -widget.paperSize.width,
          -widget.paperSize.height,
          widget.paperSize.width,
          widget.paperSize.height,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InputDecorator(
          decoration: const InputDecoration(labelText: '海报元素'),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              key: const ValueKey('element-position-selector'),
              value: selectedIndex,
              isDense: true,
              isExpanded: true,
              items: [
                for (final (index, label) in widget.labels.indexed)
                  DropdownMenuItem<int>(
                    value: index,
                    child: Text(label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (index) {
                if (index != null) widget.onSelected(index);
              },
            ),
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            _sliderRejected ? _fitError : '从纸张左上角起算',
            style: theme.textTheme.bodySmall?.copyWith(
              color: _sliderRejected
                  ? theme.colorScheme.error
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        KeyedSubtree(
          key: ValueKey((selectedIndex, selectedLabel, _resetRevision)),
          child: Column(
            children: [
              _axis(
                axis: 'x',
                label: 'X 横向',
                value: widget.position.dx,
                min: bounds.left,
                max: bounds.right,
                at: (x) => Offset(x, widget.position.dy),
              ),
              _axis(
                axis: 'y',
                label: 'Y 纵向',
                value: widget.position.dy,
                min: bounds.top,
                max: bounds.bottom,
                at: (y) => Offset(widget.position.dx, y),
              ),
            ],
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('reset-element-position'),
            onPressed: widget.enabled
                ? () {
                    widget.onReset();
                    setState(() {
                      _resetRevision++;
                      _sliderRejected = false;
                    });
                  }
                : null,
            icon: const Icon(Icons.restart_alt, size: 18),
            label: const Text('恢复此元素位置'),
          ),
        ),
      ],
    );
  }
}
