import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';

/// Compact HSV Color Wheel + Hue/Saturation/Brightness sliders + Hex input
/// + optional Saved Swatches selector.
class HsvColorPickerPanel extends StatefulWidget {
  const HsvColorPickerPanel({
    super.key,
    required this.initialColorValue,
    required this.onColorChanged,
    this.savedSwatches = const <int>[],
    this.onSelectSwatchSlot,
    this.onReplaceSwatch,
    this.onAddAndUse,
    this.showSwatchManager = true,
    this.wheelDiameter = 148.0,
  });

  final int initialColorValue;
  final ValueChanged<int> onColorChanged;
  final List<int> savedSwatches;
  final void Function(int index, int colorValue)? onSelectSwatchSlot;
  final void Function(int index, int colorValue)? onReplaceSwatch;
  final ValueChanged<int>? onAddAndUse;
  final bool showSwatchManager;
  final double wheelDiameter;

  @override
  State<HsvColorPickerPanel> createState() => _HsvColorPickerPanelState();
}

class _HsvColorPickerPanelState extends State<HsvColorPickerPanel> {
  late HSVColor _hsv;
  late TextEditingController _hexController;
  late FocusNode _hexFocusNode;
  int? _editingIndex;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(Color(widget.initialColorValue));
    _hexController = TextEditingController(text: _formatHex(_currentArgb));
    _hexFocusNode = FocusNode();
  }

  @override
  void dispose() {
    _hexController.dispose();
    _hexFocusNode.dispose();
    super.dispose();
  }

  int get _currentArgb => _hsv.toColor().toARGB32() | 0xFF000000;

  static String _formatHex(int argb) {
    return '#${(argb & 0x00FFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  void _updateHsv(HSVColor next, {bool updateHexField = true}) {
    setState(() {
      _hsv = next;
      if (updateHexField && !_hexFocusNode.hasFocus) {
        _hexController.text = _formatHex(_currentArgb);
      }
    });
    widget.onColorChanged(_currentArgb);
  }

  void _setFromColorInt(int colorValue) {
    final next = HSVColor.fromColor(Color(colorValue | 0xFF000000));
    setState(() {
      _hsv = next;
      _hexController.text = _formatHex(_currentArgb);
    });
    widget.onColorChanged(_currentArgb);
  }

  void _handleHexChanged(String raw) {
    var cleaned = raw.trim().toUpperCase();
    if (cleaned.startsWith('#')) {
      cleaned = cleaned.substring(1);
    }
    if (cleaned.length != 6) {
      return;
    }
    final parsed = int.tryParse(cleaned, radix: 16);
    if (parsed == null) {
      return;
    }
    final argb = 0xFF000000 | parsed;
    _updateHsv(
      HSVColor.fromColor(Color(argb)),
      updateHexField: false,
    );
  }

  void _handleWheelPointer(Offset localPosition, double diameter) {
    final radius = diameter * 0.5;
    final dx = localPosition.dx - radius;
    final dy = localPosition.dy - radius;
    final dist = math.sqrt(dx * dx + dy * dy);
    final sat = (dist / radius).clamp(0.0, 1.0);
    final angleDeg = (math.atan2(dy, dx) * 180.0 / math.pi + 360.0) % 360.0;
    _updateHsv(_hsv.withHue(angleDeg).withSaturation(sat));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final argb = _currentArgb;
    final currentColor = Color(argb);
    final wheelSize = widget.wheelDiameter;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Center(
          child: SizedBox(
            width: wheelSize,
            height: wheelSize,
            child: GestureDetector(
              onTapDown: (TapDownDetails d) =>
                  _handleWheelPointer(d.localPosition, wheelSize),
              onPanDown: (DragDownDetails d) =>
                  _handleWheelPointer(d.localPosition, wheelSize),
              onPanUpdate: (DragUpdateDetails d) =>
                  _handleWheelPointer(d.localPosition, wheelSize),
              child: CustomPaint(
                size: Size.square(wheelSize),
                painter: _HsvWheelPainter(
                  hue: _hsv.hue,
                  saturation: _hsv.saturation,
                  brightness: _hsv.value,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: currentColor,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: tokens.hairlineDivider,
                  width: tokens.hairlineWidth,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                key: const Key('hsv-hex-input'),
                controller: _hexController,
                focusNode: _hexFocusNode,
                maxLength: 7,
                decoration: InputDecoration(
                  labelText: 'Hex',
                  hintText: '#1C1C1E',
                  counterText: '',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                    ),
                onChanged: _handleHexChanged,
                onSubmitted: _handleHexChanged,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _HsvSliderRow(
          label: 'H',
          valueLabel: '${_hsv.hue.round()}°',
          value: _hsv.hue,
          min: 0.0,
          max: 360.0,
          activeColor: HSVColor.fromAHSV(1.0, _hsv.hue, 1.0, 1.0).toColor(),
          onChanged: (double v) => _updateHsv(_hsv.withHue(v.clamp(0.0, 360.0))),
        ),
        _HsvSliderRow(
          label: 'S',
          valueLabel: '${(_hsv.saturation * 100).round()}%',
          value: _hsv.saturation,
          min: 0.0,
          max: 1.0,
          activeColor: currentColor,
          onChanged: (double v) =>
              _updateHsv(_hsv.withSaturation(v.clamp(0.0, 1.0))),
        ),
        _HsvSliderRow(
          label: 'B',
          valueLabel: '${(_hsv.value * 100).round()}%',
          value: _hsv.value,
          min: 0.0,
          max: 1.0,
          activeColor: tokens.accent,
          onChanged: (double v) =>
              _updateHsv(_hsv.withValue(v.clamp(0.0, 1.0))),
        ),
        if (widget.showSwatchManager && widget.savedSwatches.isNotEmpty) ...<Widget>[
          Divider(height: 16, color: tokens.hairlineDivider),
          Text(
            'Saved Swatches',
            style: Theme.of(context).textTheme.labelMedium,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: <Widget>[
              for (var i = 0; i < widget.savedSwatches.length; i++)
                InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () {
                    setState(() => _editingIndex = i);
                    _setFromColorInt(widget.savedSwatches[i]);
                    widget.onSelectSwatchSlot?.call(i, widget.savedSwatches[i]);
                  },
                  child: Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _editingIndex == i
                            ? tokens.accent
                            : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: Color(widget.savedSwatches[i]),
                        shape: BoxShape.circle,
                        border: Border.all(color: tokens.hairlineDivider),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.end,
            children: <Widget>[
              if (_editingIndex != null && widget.onReplaceSwatch != null)
                OutlinedButton(
                  onPressed: () =>
                      widget.onReplaceSwatch!(_editingIndex!, argb),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: const Text('Replace Swatch'),
                ),
              if (widget.onAddAndUse != null)
                FilledButton(
                  onPressed: () => widget.onAddAndUse!(argb),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    backgroundColor: tokens.accent,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: const Text('Add & Use'),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _HsvWheelPainter extends CustomPainter {
  const _HsvWheelPainter({
    required this.hue,
    required this.saturation,
    required this.brightness,
  });

  final double hue;
  final double saturation;
  final double brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) * 0.5;
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final circleRect = Rect.fromCircle(center: center, radius: radius);

    canvas.save();
    canvas.clipPath(Path()..addOval(circleRect));

    // Hue sweep gradient.
    const hueColors = <Color>[
      Color(0xFFFF0000),
      Color(0xFFFFFF00),
      Color(0xFF00FF00),
      Color(0xFF00FFFF),
      Color(0xFF0000FF),
      Color(0xFFFF00FF),
      Color(0xFFFF0000),
    ];
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const SweepGradient(colors: hueColors).createShader(circleRect),
    );

    // Saturation radial gradient (white center -> transparent edge).
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: <Color>[Color(0xFFFFFFFF), Color(0x00FFFFFF)],
        ).createShader(circleRect),
    );

    // Brightness overlay.
    if (brightness < 0.999) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = Color.fromRGBO(0, 0, 0, (1.0 - brightness).clamp(0.0, 1.0)),
      );
    }

    canvas.restore();

    // Crisp hairline wheel border.
    canvas.drawCircle(
      center,
      radius - 0.5,
      Paint()
        ..color = const Color(0x33000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..isAntiAlias = true,
    );

    // Thumb indicator.
    final angleRad = hue * math.pi / 180.0;
    final thumbDist = saturation * (radius - 4.0);
    final thumbPos = Offset(
      center.dx + math.cos(angleRad) * thumbDist,
      center.dy + math.sin(angleRad) * thumbDist,
    );
    final selectedColor =
        HSVColor.fromAHSV(1.0, hue, saturation, brightness).toColor();

    canvas.drawCircle(
      thumbPos,
      8.0,
      Paint()
        ..color = selectedColor
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      thumbPos,
      8.0,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      thumbPos,
      9.5,
      Paint()
        ..color = const Color(0x66000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _HsvWheelPainter oldDelegate) {
    return oldDelegate.hue != hue ||
        oldDelegate.saturation != saturation ||
        oldDelegate.brightness != brightness;
  }
}

class _HsvSliderRow extends StatelessWidget {
  const _HsvSliderRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.activeColor,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final Color activeColor;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 16,
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              activeColor: activeColor,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 38,
            child: Text(
              valueLabel,
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
