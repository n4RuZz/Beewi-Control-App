import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: BeewiColors.navy,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
    ),
  );
  runApp(const BeewiApp());
}

// Charte graphique BeewiControl
class BeewiColors {
  static const Color navy = Color(0xFF23264D);
  static const Color mint = Color(0xFFA4D1CF);
  static const Color magenta = Color(0xFFB8125D);
  static const Color olive = Color(0xFFAEBE6B);
  static const Color amber = Color(0xFFF5A623);
  static const Color background = Color(0xFFFAFAFA);
  static const Color surface = Colors.white;
  static const Color textSecondary = Color(0xFF7B8190);
  static const Color border = Color(0xFFE5E8EC);
  static const Color dotInactive = Color(0xFFC7CED4);
  static const Color disabledThumb = Color(0xFFCBD5DA);
  static const Color tileMuted = Color(0xFFE3ECEE);
  static const Color swatchAreaBg = Color(0xFFF3F4F6);
  static const Color danger = Color(0xFFC62828);
  static const Color warning = Color(0xFFD97706);

  static const List<Color> swatches = [
    Color(0xFFA8CCD4), // Bleu-gris
    Color(0xFFAEBE6B), // Vert olive
    Color(0xFFD8C39E), // Sable
    Color(0xFFF2CFC7), // Rose poudré
    Color(0xFFF4B266), // Orange doux
  ];
}

// Constantes BLE du protocole BeeWi SmartPlug / SmartMeter
class BeewiBle {
  static const String uuidService = "a8b3ff00-4834-4051-89d0-3de95cddd318";
  static const String uuidRelay = "a8b3ff04-4834-4051-89d0-3de95cddd318";
  static const String uuidLed = "a8b3ff06-4834-4051-89d0-3de95cddd318";
  static const String uuidLocalTime = "a8b3fd02-4834-4051-89d0-3de95cddd318";
  static const String uuidProfileMode = "a8b3fe01-4834-4051-89d0-3de95cddd318";
  static const String uuidTimeSlots = "a8b3fe02-4834-4051-89d0-3de95cddd318";
  static const String uuidPowerHistory = "a8b3fc07-4834-4051-89d0-3de95cddd318";
  static const int maxTimeSlots = 14;
  static final RegExp macRegex = RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$');
}

/// Décodage des trames de publicité BLE SmartMeter (instantWh / cumulatedWh)
class SmartMeterReading {
  final double? instantWatts;
  final double? cumulatedWh;
  final bool? onOff;
  final int? profileMode;
  final DateTime timestamp;

  const SmartMeterReading({
    this.instantWatts,
    this.cumulatedWh,
    this.onOff,
    this.profileMode,
    required this.timestamp,
  });

  bool get hasEnergyData => instantWatts != null || cumulatedWh != null;

  String get formattedPower {
    if (instantWatts == null) return "-- W";
    return "${instantWatts!.toStringAsFixed(1)} W";
  }

  String get formattedCumulated {
    if (cumulatedWh == null) return "-- Wh";
    if (cumulatedWh! >= 1000.0) {
      return "${(cumulatedWh! / 1000.0).toStringAsFixed(2)} kWh";
    }
    return "${cumulatedWh!.toStringAsFixed(1)} Wh";
  }

  /// Parse une trame brute [13, b, 10, attrId, value...]
  static SmartMeterReading? parseRawBytes(List<int> raw) {
    if (raw.length < 4 || raw[0] != 13 || raw[2] != 10) return null;

    final bd = ByteData.sublistView(Uint8List.fromList(raw));
    int offset = 3;
    bool? onOff;
    int? profileMode;
    double? instantWatts;
    double? cumulatedWh;

    while (offset < raw.length) {
      final tag = raw[offset++];
      switch (tag) {
        case 3: // POWER_OUTPUT
          if (offset >= raw.length) return null;
          onOff = raw[offset++] == 1;
          break;
        case 10: // PROG_MODE
          if (offset >= raw.length) return null;
          profileMode = raw[offset++];
          break;
        case 13: // INSTANT_PWR (Int16 / 10)
          if (offset + 2 > raw.length) return null;
          instantWatts = bd.getInt16(offset, Endian.little) / 10.0;
          offset += 2;
          break;
        case 14: // POWER_INDEX (Int32 / 10)
          if (offset + 4 > raw.length) return null;
          cumulatedWh = bd.getInt32(offset, Endian.little) / 10.0;
          offset += 4;
          break;
        default:
          offset = raw.length;
          break;
      }
    }

    if (onOff == null &&
        profileMode == null &&
        instantWatts == null &&
        cumulatedWh == null) {
      return null;
    }

    return SmartMeterReading(
      instantWatts: instantWatts,
      cumulatedWh: cumulatedWh,
      onOff: onOff,
      profileMode: profileMode,
      timestamp: DateTime.now(),
    );
  }

  static SmartMeterReading? fromAdvertisement(AdvertisementData adv) {
    for (final entry in adv.manufacturerData.entries) {
      final companyId = entry.key;
      final payload = entry.value;
      final reconstructed = <int>[
        companyId & 0xFF,
        (companyId >> 8) & 0xFF,
        ...payload,
      ];
      final parsed = parseRawBytes(reconstructed) ?? parseRawBytes(payload);
      if (parsed != null) return parsed;
    }
    return null;
  }
}

/// Configuration d'une prise (sérialisable JSON pour le multi-prises)
class PlugConfig {
  final String id;
  final String name;
  final String group;
  final int colorIndex;
  final int iconIndex;
  final String mac;

  const PlugConfig({
    required this.id,
    required this.name,
    required this.group,
    required this.colorIndex,
    required this.iconIndex,
    required this.mac,
  });

  static const List<String> groups = [
    "Ma maison",
    "Salon",
    "Chambre",
    "Cuisine",
    "Bureau",
    "Garage",
    "Extérieur",
  ];

  static const List<IconData> icons = [
    Icons.power_rounded,
    Icons.lightbulb_outline_rounded,
    Icons.thermostat_rounded,
    Icons.tv_rounded,
    Icons.coffee_rounded,
    Icons.air_rounded,
  ];

  static const List<String> iconLabels = [
    "Prise",
    "Lampe",
    "Chauffage",
    "TV",
    "Cafetière",
    "Ventilo",
  ];

  PlugConfig copyWith({
    String? id,
    String? name,
    String? group,
    int? colorIndex,
    int? iconIndex,
    String? mac,
  }) {
    return PlugConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      group: group ?? this.group,
      colorIndex: colorIndex ?? this.colorIndex,
      iconIndex: iconIndex ?? this.iconIndex,
      mac: mac ?? this.mac,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'group': group,
        'colorIndex': colorIndex,
        'iconIndex': iconIndex,
        'mac': mac,
      };

  factory PlugConfig.fromJson(Map<String, dynamic> json) {
    final colorIdx = (json['colorIndex'] is int ? json['colorIndex'] as int : 0)
        .clamp(0, BeewiColors.swatches.length - 1);
    final iconIdx = (json['iconIndex'] is int ? json['iconIndex'] as int : 0)
        .clamp(0, icons.length - 1);
    return PlugConfig(
      id: (json['id'] as String?) ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      name: (json['name'] as String?) ?? "Prise connectée",
      group: (json['group'] as String?) ?? "Ma maison",
      colorIndex: colorIdx,
      iconIndex: iconIdx,
      mac: MacAddressInputFormatter.formatString((json['mac'] as String?) ?? ""),
    );
  }
}

/// Résultat typé de l'écran de personnalisation
class PlugEditResult {
  final PlugConfig? config;
  final bool deleted;

  const PlugEditResult({this.config, this.deleted = false});
}

/// Plage horaire individuelle (la prise en mémorise jusqu'à 14)
class ScheduleSlot {
  final TimeOfDay start;
  final TimeOfDay end;
  final List<bool> days; // 7 éléments : Lun..Dim

  const ScheduleSlot({
    required this.start,
    required this.end,
    required this.days,
  });

  static String _two(int n) => n.toString().padLeft(2, '0');

  int get startByte => ((start.hour * 60 + start.minute) ~/ 10).clamp(0, 143);
  int get endByte => ((end.hour * 60 + end.minute) ~/ 10).clamp(0, 143);

  TimeOfDay get roundedStart =>
      TimeOfDay(hour: (startByte * 10) ~/ 60, minute: (startByte * 10) % 60);

  TimeOfDay get roundedEnd =>
      TimeOfDay(hour: (endByte * 10) ~/ 60, minute: (endByte * 10) % 60);

  int get daysMask {
    int mask = 0;
    for (int i = 0; i < 7 && i < days.length; i++) {
      if (days[i]) mask |= (1 << i);
    }
    return mask;
  }

  String get timeRangeLabel =>
      "${_two(roundedStart.hour)}:${_two(roundedStart.minute)} → ${_two(roundedEnd.hour)}:${_two(roundedEnd.minute)}";

  String get daysSummary {
    final activeCount = days.where((d) => d).length;
    if (activeCount == 7) return "Tous les jours";
    if (activeCount == 5 &&
        days[0] &&
        days[1] &&
        days[2] &&
        days[3] &&
        days[4] &&
        !days[5] &&
        !days[6]) {
      return "Lun – Ven";
    }
    if (activeCount == 2 && days[5] && days[6]) return "Week-end";
    if (activeCount == 0) return "Aucun jour";
    const names = ["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"];
    final parts = <String>[];
    for (int i = 0; i < 7; i++) {
      if (days[i]) parts.add(names[i]);
    }
    return parts.join(" ");
  }

  ScheduleSlot copyWith({
    TimeOfDay? start,
    TimeOfDay? end,
    List<bool>? days,
  }) {
    return ScheduleSlot(
      start: start ?? this.start,
      end: end ?? this.end,
      days: days ?? List<bool>.from(this.days),
    );
  }
}

class BeewiApp extends StatelessWidget {
  const BeewiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BeewiControl',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: BeewiColors.background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: BeewiColors.navy,
          primary: BeewiColors.navy,
          secondary: BeewiColors.magenta,
          surface: BeewiColors.surface,
        ),
      ),
      home: const PlugControlPage(),
    );
  }
}

/// Formate automatiquement la saisie en adresse MAC : 5C:XX:XX:XX:XX:XX
class MacAddressInputFormatter extends TextInputFormatter {
  static final RegExp _macPrefix = RegExp(r'^MAC\s*:?\s*');
  static final RegExp _hexChar = RegExp(r'[0-9A-F]');

  static String formatString(String input) {
    final raw = input.toUpperCase().replaceFirst(_macPrefix, '');
    final hexBuffer = StringBuffer();
    for (int i = 0; i < raw.length && hexBuffer.length < 12; i++) {
      if (_hexChar.hasMatch(raw[i])) hexBuffer.write(raw[i]);
    }
    final hex = hexBuffer.toString();
    final out = StringBuffer();
    for (int i = 0; i < hex.length; i++) {
      if (i > 0 && i % 2 == 0) out.write(':');
      out.write(hex[i]);
    }
    return out.toString();
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var rawText = newValue.text.toUpperCase();
    var selectionEnd = newValue.selection.end;

    final prefixMatch = _macPrefix.firstMatch(rawText);
    if (prefixMatch != null) {
      final stripLen = prefixMatch.end;
      rawText = rawText.substring(stripLen);
      selectionEnd = (selectionEnd - stripLen).clamp(0, rawText.length);
    }

    final hexBuffer = StringBuffer();
    int hexCharsBeforeCursor = 0;
    for (int i = 0; i < rawText.length; i++) {
      final ch = rawText[i];
      if (_hexChar.hasMatch(ch) && hexBuffer.length < 12) {
        hexBuffer.write(ch);
        if (i < selectionEnd) hexCharsBeforeCursor++;
      }
    }

    final hex = hexBuffer.toString();
    final formatted = StringBuffer();
    for (int i = 0; i < hex.length; i++) {
      if (i > 0 && i % 2 == 0) formatted.write(':');
      formatted.write(hex[i]);
    }

    int newCursor = hexCharsBeforeCursor;
    if (hexCharsBeforeCursor > 0) {
      newCursor += (hexCharsBeforeCursor - 1) ~/ 2;
    }
    final result = formatted.toString();
    newCursor = newCursor.clamp(0, result.length);

    return TextEditingValue(
      text: result,
      selection: TextSelection.collapsed(offset: newCursor),
    );
  }
}

/// Icône vectorielle hexagonale BeewiControl
class _BeewiHexPainter extends CustomPainter {
  final Color hexColor;
  final Color dotColor;

  const _BeewiHexPainter({
    this.hexColor = BeewiColors.mint,
    this.dotColor = BeewiColors.magenta,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = w * 0.095;

    final paint = Paint()
      ..color = hexColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()
      ..moveTo(w * 0.35, h * 0.27)
      ..lineTo(w * 0.14, h * 0.39)
      ..lineTo(w * 0.14, h * 0.74)
      ..lineTo(w * 0.50, h * 0.93)
      ..lineTo(w * 0.86, h * 0.74)
      ..lineTo(w * 0.86, h * 0.39)
      ..lineTo(w * 0.65, h * 0.27);
    canvas.drawPath(path, paint);

    canvas.drawLine(
      Offset(w * 0.50, h * 0.26),
      Offset(w * 0.50, h * 0.57),
      paint,
    );

    final dotPaint = Paint()..color = dotColor;
    canvas.drawCircle(Offset(w * 0.50, h * 0.10), stroke * 0.65, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _BeewiHexPainter oldDelegate) =>
      oldDelegate.hexColor != hexColor || oldDelegate.dotColor != dotColor;
}

/// Logo complet BeewiControl
class BeewiBrandLogo extends StatelessWidget {
  final bool onDark;
  final double iconSize;
  final bool horizontal;

  const BeewiBrandLogo({
    super.key,
    this.onDark = true,
    this.iconSize = 44,
    this.horizontal = false,
  });

  @override
  Widget build(BuildContext context) {
    final titleColor = onDark ? Colors.white : BeewiColors.navy;
    final iconWidget = CustomPaint(
      size: Size(iconSize, iconSize),
      painter: const _BeewiHexPainter(),
    );
    final textWidget = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          horizontal ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Text(
          "beewi",
          style: TextStyle(
            color: titleColor,
            fontSize: iconSize * 0.48,
            fontWeight: FontWeight.w800,
            height: 0.95,
            letterSpacing: -0.5,
          ),
        ),
        Text(
          "control",
          style: TextStyle(
            color: BeewiColors.mint,
            fontSize: iconSize * 0.34,
            fontWeight: FontWeight.w500,
            height: 1.0,
            letterSpacing: 0.4,
          ),
        ),
      ],
    );

    if (horizontal) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          iconWidget,
          const SizedBox(width: 8),
          textWidget,
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        iconWidget,
        const SizedBox(height: 6),
        textWidget,
      ],
    );
  }
}

/// Graphique en barres interactif de consommation sur 24 heures (SmartMeter)
class PowerHistoryChart extends StatelessWidget {
  final List<int> hourlyValues;
  final int? selectedHour;
  final ValueChanged<int> onSelectHour;

  const PowerHistoryChart({
    super.key,
    required this.hourlyValues,
    required this.selectedHour,
    required this.onSelectHour,
  });

  String _formatWh(int wh) {
    if (wh >= 1000) return "${(wh / 1000.0).toStringAsFixed(2)} kWh";
    return "$wh Wh";
  }

  @override
  Widget build(BuildContext context) {
    final total = hourlyValues.fold<int>(0, (sum, v) => sum + v);
    int maxVal = 0;
    int peakHour = 0;
    for (int i = 0; i < hourlyValues.length; i++) {
      if (hourlyValues[i] > maxVal) {
        maxVal = hourlyValues[i];
        peakHour = i;
      }
    }
    final safeMax = maxVal > 0 ? maxVal : 1;
    final inspected = selectedHour != null && selectedHour! < hourlyValues.length
        ? selectedHour!
        : peakHour;
    final inspectedLabel =
        "${inspected.toString().padLeft(2, '0')}h–${((inspected + 1) % 24).toString().padLeft(2, '0')}h";

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: BeewiColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: BeewiColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Historique 24h",
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: BeewiColors.navy,
                    ),
                  ),
                  Text(
                    "Total : ${_formatWh(total)}",
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: BeewiColors.textSecondary,
                    ),
                  ),
                ],
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: BeewiColors.border),
                ),
                child: Text(
                  "$inspectedLabel : ${hourlyValues[inspected]} Wh",
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: BeewiColors.magenta,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 104,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(hourlyValues.length, (i) {
                final val = hourlyValues[i];
                final frac = (val / safeMax).clamp(0.0, 1.0);
                final isSelected = i == inspected;
                final isPeak = i == peakHour && maxVal > 0;
                final barColor = isSelected
                    ? BeewiColors.magenta
                    : isPeak
                        ? BeewiColors.amber
                        : val > 0
                            ? BeewiColors.navy
                            : BeewiColors.border;

                return Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onSelectHour(i);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.5),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          height: val > 0 ? (frac * 94).clamp(6.0, 94.0) : 4.0,
                          decoration: BoxDecoration(
                            color: barColor,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(3),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 6),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "00h",
                style:
                    TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
              ),
              Text(
                "06h",
                style:
                    TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
              ),
              Text(
                "12h",
                style:
                    TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
              ),
              Text(
                "18h",
                style:
                    TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
              ),
              Text(
                "23h",
                style:
                    TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Frise chronologique 24h
class ScheduleTimelineBar extends StatelessWidget {
  final List<ScheduleSlot> slots;

  const ScheduleTimelineBar({super.key, required this.slots});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 14,
          width: double.infinity,
          child: CustomPaint(
            painter: _TimelinePainter(slots: slots),
          ),
        ),
        const SizedBox(height: 4),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              "00h",
              style: TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
            ),
            Text(
              "06h",
              style: TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
            ),
            Text(
              "12h",
              style: TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
            ),
            Text(
              "18h",
              style: TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
            ),
            Text(
              "24h",
              style: TextStyle(fontSize: 10, color: BeewiColors.textSecondary),
            ),
          ],
        ),
      ],
    );
  }
}

class _TimelinePainter extends CustomPainter {
  final List<ScheduleSlot> slots;

  const _TimelinePainter({required this.slots});

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = BeewiColors.tileMuted;
    final bgRRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      const Radius.circular(7),
    );
    canvas.drawRRect(bgRRect, bgPaint);

    canvas.save();
    canvas.clipRRect(bgRRect);

    final activePaint = Paint()..color = BeewiColors.magenta;
    for (final s in slots) {
      if (s.daysMask == 0) continue;
      final startFrac = s.startByte / 144.0;
      final endFrac = s.endByte / 144.0;
      if (endFrac > startFrac) {
        canvas.drawRect(
          Rect.fromLTWH(
            startFrac * size.width,
            0,
            (endFrac - startFrac) * size.width,
            size.height,
          ),
          activePaint,
        );
      } else if (endFrac < startFrac) {
        canvas.drawRect(
          Rect.fromLTWH(
            startFrac * size.width,
            0,
            (1.0 - startFrac) * size.width,
            size.height,
          ),
          activePaint,
        );
        canvas.drawRect(
          Rect.fromLTWH(0, 0, endFrac * size.width, size.height),
          activePaint,
        );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TimelinePainter oldDelegate) => true;
}

/// Notification flottante en haut de l'écran (3 secondes)
void showTopBanner(
  BuildContext context,
  String message, {
  bool isError = false,
  IconData? icon,
}) {
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return;

  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _TopToastWidget(
      message: message,
      isError: isError,
      icon: icon,
      onDismiss: () => entry.remove(),
    ),
  );
  overlay.insert(entry);
}

class _TopToastWidget extends StatefulWidget {
  final String message;
  final bool isError;
  final IconData? icon;
  final VoidCallback onDismiss;

  const _TopToastWidget({
    required this.message,
    required this.isError,
    required this.onDismiss,
    this.icon,
  });

  @override
  State<_TopToastWidget> createState() => _TopToastWidgetState();
}

class _TopToastWidgetState extends State<_TopToastWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<Offset> _slide;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _slide = Tween<Offset>(
      begin: const Offset(0, -1.2),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));

    _ctrl.forward();
    _timer = Timer(const Duration(seconds: 3), () async {
      if (!mounted) return;
      await _ctrl.reverse();
      if (mounted) widget.onDismiss();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    return Positioned(
      top: topPadding + 10,
      left: 16,
      right: 16,
      child: SlideTransition(
        position: _slide,
        child: Material(
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: widget.isError ? BeewiColors.danger : BeewiColors.navy,
              borderRadius: BorderRadius.circular(10),
              boxShadow: const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, 0.22),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                Icon(
                  widget.icon ??
                      (widget.isError
                          ? Icons.error_outline_rounded
                          : Icons.check_circle_outline_rounded),
                  color: Colors.white,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.message,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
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
}

/// Titre de section
class BeewiSectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;

  const BeewiSectionHeader({
    super.key,
    required this.icon,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, color: BeewiColors.magenta, size: 22),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: BeewiColors.navy,
                fontSize: 18,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 5),
            Container(width: 34, height: 2.5, color: BeewiColors.navy),
          ],
        ),
      ],
    );
  }
}

/// Bouton blanc à bordure magenta
class BeewiOutlinedButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final double? minWidth;
  final double height;

  const BeewiOutlinedButton({
    super.key,
    required this.label,
    this.onPressed,
    this.minWidth,
    this.height = 44,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: minWidth,
      height: height,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: BeewiColors.navy,
          side: BorderSide(
            color: onPressed != null ? BeewiColors.magenta : BeewiColors.border,
            width: 1.2,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 14),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: onPressed != null
                ? BeewiColors.navy
                : BeewiColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// Interrupteur pilule
class BeewiToggleSwitch extends StatelessWidget {
  final bool value;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  const BeewiToggleSwitch({
    super.key,
    required this.value,
    this.enabled = true,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = enabled ? BeewiColors.navy : BeewiColors.border;
    final thumbColor = !enabled
        ? BeewiColors.disabledThumb
        : value
            ? BeewiColors.magenta
            : BeewiColors.navy;

    return GestureDetector(
      onTap: enabled && onChanged != null
          ? () {
              HapticFeedback.lightImpact();
              onChanged!(!value);
            }
          : null,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 50,
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor, width: 1.5),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 17,
              height: 17,
              decoration: BoxDecoration(
                color: thumbColor,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Modèle typé pour les diapositives du didacticiel
class _OnboardingSlide {
  final IconData icon;
  final IconData badgeIcon;
  final Color bg;
  final String title;
  final String desc;

  const _OnboardingSlide({
    required this.icon,
    required this.badgeIcon,
    required this.bg,
    required this.title,
    required this.desc,
  });
}

/// Didacticiel interactif en 4 écrans avec pictos modernes
class OnboardingTutorialPage extends StatefulWidget {
  final VoidCallback onComplete;

  const OnboardingTutorialPage({super.key, required this.onComplete});

  @override
  State<OnboardingTutorialPage> createState() => _OnboardingTutorialPageState();
}

class _OnboardingTutorialPageState extends State<OnboardingTutorialPage> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  static const List<_OnboardingSlide> _slides = [
    _OnboardingSlide(
      icon: Icons.home_rounded,
      badgeIcon: Icons.auto_awesome_rounded,
      bg: Color(0xFFE8F4F3),
      title: "Bienvenue sur BeewiControl",
      desc:
          "Pilotez toutes vos prises connectées simplement en Bluetooth direct, sans compte ni cloud.",
    ),
    _OnboardingSlide(
      icon: Icons.bluetooth_searching_rounded,
      badgeIcon: Icons.power_rounded,
      bg: Color(0xFFFCE9F1),
      title: "Multi-prises & Auto-connexion",
      desc:
          "Ajoutez vos prises (Salon, Chambre, Bureau...) et basculez de l'une à l'autre d'un seul geste.",
    ),
    _OnboardingSlide(
      icon: Icons.bolt_rounded,
      badgeIcon: Icons.bar_chart_rounded,
      bg: Color(0xFFFFF4E3),
      title: "Consommation & Historique 24h",
      desc:
          "Suivez la puissance en Watts, les kWh cumulés et le graphique horaire 24h des prises SmartMeter.",
    ),
    _OnboardingSlide(
      icon: Icons.calendar_month_rounded,
      badgeIcon: Icons.schedule_rounded,
      bg: Color(0xFFF0F4E1),
      title: "Scénarios & Multi-plages",
      desc:
          "Jusqu'à 14 plages horaires mémorisées dans la prise et des scénarios prêts à l'emploi en 1 clic.",
    ),
  ];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _next() {
    HapticFeedback.selectionClick();
    if (_currentPage < _slides.length - 1) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    } else {
      widget.onComplete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _currentPage == _slides.length - 1;

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const BeewiBrandLogo(
                    onDark: false,
                    iconSize: 28,
                    horizontal: true,
                  ),
                  TextButton(
                    onPressed: widget.onComplete,
                    child: const Text(
                      "Passer",
                      style: TextStyle(
                        color: BeewiColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _slides.length,
                onPageChanged: (i) => setState(() => _currentPage = i),
                itemBuilder: (context, index) {
                  final s = _slides[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 148,
                              height: 148,
                              decoration: BoxDecoration(
                                color: s.bg,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                s.icon,
                                size: 68,
                                color: BeewiColors.navy,
                              ),
                            ),
                            Positioned(
                              right: 4,
                              bottom: 4,
                              child: Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: BeewiColors.magenta,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 3,
                                  ),
                                ),
                                child: Icon(
                                  s.badgeIcon,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 38),
                        Text(
                          s.title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: BeewiColors.navy,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          s.desc,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: BeewiColors.textSecondary,
                            fontSize: 15,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(_slides.length, (i) {
                final active = i == _currentPage;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  width: active ? 22 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color:
                        active ? BeewiColors.magenta : BeewiColors.dotInactive,
                    borderRadius: BorderRadius.circular(10),
                  ),
                );
              }),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(26, 24, 26, 24),
              child: SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: BeewiColors.magenta,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  onPressed: _next,
                  child: Text(
                    isLast ? "Commencer" : "Suivant",
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Vérifie les permissions et l'état du Bluetooth ; affiche la modale si éteint
Future<bool> ensureBluetoothOn(
  BuildContext context, {
  bool silent = false,
}) async {
  await [
    Permission.bluetoothScan,
    Permission.bluetoothConnect,
    Permission.location,
  ].request();

  try {
    final state = await FlutterBluePlus.adapterState
        .where((s) => s != BluetoothAdapterState.unknown)
        .first
        .timeout(const Duration(seconds: 2));
    if (state == BluetoothAdapterState.on) return true;
    if (silent || !context.mounted) return false;

    final askedTurnOn = await showBluetoothOffDialog(context);
    if (!askedTurnOn) return false;

    try {
      final newState = await FlutterBluePlus.adapterState
          .where((s) => s == BluetoothAdapterState.on)
          .first
          .timeout(const Duration(seconds: 4));
      return newState == BluetoothAdapterState.on;
    } catch (_) {
      return false;
    }
  } catch (_) {
    return true;
  }
}

Future<bool> showBluetoothOffDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: const Color.fromRGBO(35, 38, 77, 0.45),
    builder: (ctx) {
      return Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Bluetooth désactivé",
                    style: TextStyle(
                      color: BeewiColors.navy,
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    "Votre Bluetooth est désactivé. Activez-le pour piloter votre prise connectée.",
                    style: TextStyle(
                      color: BeewiColors.textSecondary,
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Center(
                    child: BeewiOutlinedButton(
                      label: "Activer",
                      minWidth: 120,
                      height: 40,
                      onPressed: () async {
                        try {
                          await FlutterBluePlus.turnOn();
                        } catch (_) {}
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      },
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 6,
              top: 6,
              child: IconButton(
                icon: const Icon(
                  Icons.close_rounded,
                  color: BeewiColors.dotInactive,
                  size: 22,
                ),
                onPressed: () => Navigator.of(ctx).pop(false),
              ),
            ),
          ],
        ),
      );
    },
  );
  return result ?? false;
}

/// Écran "Ajouter un objet"
class AddObjectPage extends StatelessWidget {
  final int existingCount;

  const AddObjectPage({super.key, required this.existingCount});

  Future<void> _openSmartPlugSetup(BuildContext context) async {
    final ready = await ensureBluetoothOn(context);
    if (!ready || !context.mounted) return;

    final freshConfig = PlugConfig(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: existingCount == 0
          ? "Prise connectée"
          : "Prise ${existingCount + 1}",
      group: "Ma maison",
      colorIndex: existingCount % BeewiColors.swatches.length,
      iconIndex: 0,
      mac: "",
    );

    final result = await Navigator.of(context).push<PlugEditResult>(
      MaterialPageRoute(
        builder: (_) => PersonalizePlugPage(
          initialConfig: freshConfig,
          allowBluetoothScan: true,
          canDelete: false,
        ),
      ),
    );
    if (result?.config != null && context.mounted) {
      Navigator.of(context).pop(result!.config);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 8, top: 6),
                child: IconButton(
                  icon: const Icon(
                    Icons.close_rounded,
                    color: BeewiColors.navy,
                    size: 28,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(26, 8, 26, 28),
                children: [
                  const BeewiSectionHeader(
                    icon: Icons.power_rounded,
                    title: "Prises",
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    onTap: () => _openSmartPlugSetup(context),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 2,
                      ),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              "Prise télécommandée / SmartMeter",
                              style: TextStyle(
                                color: BeewiColors.navy,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Container(
                            margin: const EdgeInsets.only(right: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: BeewiColors.mint,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Text(
                              "BLE",
                              style: TextStyle(
                                color: BeewiColors.navy,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: BeewiColors.magenta,
                            size: 24,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Écran "Personnalisation & Groupe"
class PersonalizePlugPage extends StatefulWidget {
  final PlugConfig initialConfig;
  final bool allowBluetoothScan;
  final bool canDelete;

  const PersonalizePlugPage({
    super.key,
    required this.initialConfig,
    this.allowBluetoothScan = false,
    this.canDelete = false,
  });

  @override
  State<PersonalizePlugPage> createState() => _PersonalizePlugPageState();
}

class _PersonalizePlugPageState extends State<PersonalizePlugPage> {
  late TextEditingController _nameController;
  late TextEditingController _macController;
  late String _selectedGroup;
  late int _colorIndex;
  late int _iconIndex;

  bool _isScanning = false;
  List<ScanResult> _scanResults = [];
  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<bool>? _isScanningSub;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialConfig.name);
    _macController = TextEditingController(
      text: MacAddressInputFormatter.formatString(widget.initialConfig.mac),
    );
    _selectedGroup = PlugConfig.groups.contains(widget.initialConfig.group)
        ? widget.initialConfig.group
        : PlugConfig.groups.first;
    _colorIndex = widget.initialConfig.colorIndex
        .clamp(0, BeewiColors.swatches.length - 1);
    _iconIndex =
        widget.initialConfig.iconIndex.clamp(0, PlugConfig.icons.length - 1);

    _isScanningSub = FlutterBluePlus.isScanning.listen((scanning) {
      if (mounted) setState(() => _isScanning = scanning);
    });
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _isScanningSub?.cancel();
    FlutterBluePlus.stopScan().catchError((_) {});
    _nameController.dispose();
    _macController.dispose();
    super.dispose();
  }

  bool _looksLikeSmartPlug(ScanResult r) {
    final name = (r.advertisementData.advName.isNotEmpty
            ? r.advertisementData.advName
            : r.device.platformName)
        .toLowerCase();
    final hasService = r.advertisementData.serviceUuids
        .any((g) => g.toString().toLowerCase() == BeewiBle.uuidService);
    final hasMeterAdv =
        SmartMeterReading.fromAdvertisement(r.advertisementData) != null;
    return hasService ||
        hasMeterAdv ||
        name.contains('beewi') ||
        name.contains('smartplug') ||
        name.contains('smartmeter') ||
        name.contains('plug');
  }

  Future<void> _startScan() async {
    final ready = await ensureBluetoothOn(context);
    if (!ready || !mounted) return;

    await _scanSub?.cancel();
    setState(() {
      _scanResults = [];
      _isScanning = true;
    });

    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      if (!mounted) return;
      final sorted = List<ScanResult>.from(results)
        ..sort((a, b) {
          final aPlug = _looksLikeSmartPlug(a) ? 0 : 1;
          final bPlug = _looksLikeSmartPlug(b) ? 0 : 1;
          if (aPlug != bPlug) return aPlug.compareTo(bPlug);
          return b.rssi.compareTo(a.rssi);
        });
      setState(() => _scanResults = sorted);
    });

    try {
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 5));
    } catch (e) {
      if (mounted) {
        setState(() => _isScanning = false);
        showTopBanner(context, "Erreur scan Bluetooth : $e", isError: true);
      }
    }
  }

  Future<void> _pickIconSheet() async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const BeewiSectionHeader(
                icon: Icons.photo_camera_outlined,
                title: "Icône de l'objet",
              ),
              const SizedBox(height: 18),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 3,
                childAspectRatio: 1.15,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                children: List.generate(PlugConfig.icons.length, (i) {
                  final active = i == _iconIndex;
                  return InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      Navigator.of(ctx).pop(i);
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      decoration: BoxDecoration(
                        color: BeewiColors.swatches[_colorIndex],
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color:
                              active ? BeewiColors.navy : Colors.transparent,
                          width: 2.2,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            PlugConfig.icons[i],
                            color: BeewiColors.navy,
                            size: 28,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            PlugConfig.iconLabels[i],
                            style: const TextStyle(
                              color: BeewiColors.navy,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ],
          ),
        );
      },
    );
    if (selected != null && mounted) {
      setState(() => _iconIndex = selected);
    }
  }

  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text(
          "Supprimer cette prise ?",
          style: TextStyle(color: BeewiColors.navy, fontSize: 18),
        ),
        content: Text(
          "« ${widget.initialConfig.name} » sera retirée de votre liste BeewiControl.",
          style: const TextStyle(color: BeewiColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text("Annuler"),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              "Supprimer",
              style: TextStyle(color: BeewiColors.danger),
            ),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      Navigator.of(context).pop(const PlugEditResult(deleted: true));
    }
  }

  void _submit() {
    final name = _nameController.text.trim().isEmpty
        ? "Prise connectée"
        : _nameController.text.trim();
    final mac =
        MacAddressInputFormatter.formatString(_macController.text.trim());
    if (mac.isEmpty || !BeewiBle.macRegex.hasMatch(mac)) {
      showTopBanner(
        context,
        "Adresse MAC requise (format : 5C:XX:XX:XX:XX:XX).",
        isError: true,
      );
      return;
    }

    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(
      PlugEditResult(
        config: PlugConfig(
          id: widget.initialConfig.id,
          name: name,
          group: _selectedGroup,
          colorIndex: _colorIndex,
          iconIndex: _iconIndex,
          mac: mac,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedColor = BeewiColors.swatches[_colorIndex];

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 8, top: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: BeewiColors.navy,
                      size: 28,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  if (widget.canDelete)
                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: BeewiColors.danger,
                        size: 24,
                      ),
                      tooltip: "Supprimer cette prise",
                      onPressed: _confirmDelete,
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(26, 8, 26, 20),
                children: [
                  const BeewiSectionHeader(
                    icon: Icons.tune_rounded,
                    title: "Personnalisation",
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _nameController,
                    style: const TextStyle(
                      color: BeewiColors.navy,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                    decoration: const InputDecoration(
                      hintText: "Nom de la prise (ex : Lampe salon)",
                      hintStyle: TextStyle(color: BeewiColors.dotInactive),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: BeewiColors.border),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide:
                            BorderSide(color: BeewiColors.navy, width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: GestureDetector(
                      onTap: _pickIconSheet,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 90,
                        height: 90,
                        decoration: BoxDecoration(
                          color: selectedColor,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          PlugConfig.icons[_iconIndex],
                          color: BeewiColors.navy,
                          size: 46,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: InkWell(
                            onTap: _pickIconSheet,
                            borderRadius: BorderRadius.circular(4),
                            child: Container(
                              decoration: BoxDecoration(
                                color: BeewiColors.swatchAreaBg,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Icon(
                                Icons.photo_camera_rounded,
                                color: BeewiColors.magenta,
                                size: 24,
                              ),
                            ),
                          ),
                        ),
                      ),
                      ...List.generate(BeewiColors.swatches.length, (i) {
                        final active = i == _colorIndex;
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: AspectRatio(
                              aspectRatio: 1,
                              child: InkWell(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _colorIndex = i);
                                },
                                borderRadius: BorderRadius.circular(4),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: BeewiColors.swatches[i],
                                    borderRadius: BorderRadius.circular(4),
                                    border: active
                                        ? Border.all(
                                            color: BeewiColors.navy,
                                            width: 2.2,
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                  const SizedBox(height: 32),
                  const BeewiSectionHeader(
                    icon: Icons.home_outlined,
                    title: "Groupe",
                  ),
                  const SizedBox(height: 14),
                  Container(
                    decoration: const BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: BeewiColors.border),
                      ),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _selectedGroup,
                        isExpanded: true,
                        icon: const Icon(
                          Icons.arrow_drop_down_rounded,
                          color: BeewiColors.magenta,
                          size: 28,
                        ),
                        style: const TextStyle(
                          color: BeewiColors.navy,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                        items: PlugConfig.groups
                            .map(
                              (g) => DropdownMenuItem(value: g, child: Text(g)),
                            )
                            .toList(),
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedGroup = val);
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  const BeewiSectionHeader(
                    icon: Icons.bluetooth_rounded,
                    title: "Adresse Bluetooth",
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _macController,
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [MacAddressInputFormatter()],
                    style: const TextStyle(
                      color: BeewiColors.navy,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.9,
                    ),
                    decoration: const InputDecoration(
                      prefixIcon: Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: Text(
                          "MAC :",
                          style: TextStyle(
                            color: BeewiColors.magenta,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      prefixIconConstraints:
                          BoxConstraints(minWidth: 0, minHeight: 0),
                      hintText: "5C:XX:XX:XX:XX:XX",
                      hintStyle: TextStyle(
                        color: BeewiColors.dotInactive,
                        fontWeight: FontWeight.w500,
                      ),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: BeewiColors.border),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide:
                            BorderSide(color: BeewiColors.navy, width: 1.5),
                      ),
                    ),
                  ),
                  if (widget.allowBluetoothScan) ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _isScanning ? null : _startScan,
                        icon: _isScanning
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: BeewiColors.magenta,
                                ),
                              )
                            : const Icon(
                                Icons.bluetooth_searching_rounded,
                                color: BeewiColors.magenta,
                                size: 19,
                              ),
                        label: Text(
                          _isScanning
                              ? "Recherche en cours (5 s)..."
                              : "Rechercher la prise en Bluetooth",
                          style: const TextStyle(
                            color: BeewiColors.navy,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    if (_scanResults.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        decoration: BoxDecoration(
                          color: BeewiColors.background,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: BeewiColors.border),
                        ),
                        child: Column(
                          children: _scanResults.take(6).map((r) {
                            final rawName =
                                r.advertisementData.advName.isNotEmpty
                                    ? r.advertisementData.advName
                                    : r.device.platformName;
                            final mac = MacAddressInputFormatter.formatString(
                              r.device.remoteId.str,
                            );
                            final isPlug = _looksLikeSmartPlug(r);
                            final meter = SmartMeterReading.fromAdvertisement(
                              r.advertisementData,
                            );
                            final meterSuffix =
                                meter != null && meter.hasEnergyData
                                    ? " • ${meter.formattedPower}"
                                    : "";
                            return ListTile(
                              dense: true,
                              leading: Icon(
                                isPlug
                                    ? Icons.power_rounded
                                    : Icons.bluetooth_rounded,
                                color: isPlug
                                    ? BeewiColors.magenta
                                    : BeewiColors.textSecondary,
                                size: 20,
                              ),
                              title: Text(
                                rawName.isNotEmpty ? rawName : "Appareil BLE",
                                style: const TextStyle(
                                  color: BeewiColors.navy,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                "MAC : $mac${isPlug ? ' • Prise détectée' : ''}$meterSuffix",
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                color: BeewiColors.magenta,
                              ),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                FlutterBluePlus.stopScan().catchError((_) {});
                                setState(() {
                                  _macController.text = mac;
                                  _isScanning = false;
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(26, 8, 26, 20),
              child: BeewiOutlinedButton(
                label: "Valider",
                minWidth: double.infinity,
                height: 46,
                onPressed: _submit,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Écran principal BeewiControl (Multi-prises + Multi-plages + SmartMeter + Historique 24h)
class PlugControlPage extends StatefulWidget {
  const PlugControlPage({super.key});

  @override
  State<PlugControlPage> createState() => _PlugControlPageState();
}

class _PlugControlPageState extends State<PlugControlPage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final PageController _heroController = PageController();

  static const String _prefPlugsJsonKey = "beewi_plugs_json_v3";
  static const String _prefActivePlugIdKey = "beewi_active_plug_id_v3";
  static const String _prefLegacyMacKey = "beewi_saved_mac";
  static const String _prefLegacyNameKey = "beewi_device_name";
  static const String _prefLegacyGroupKey = "beewi_device_group";
  static const String _prefLegacyColorKey = "beewi_tile_color_index";
  static const String _prefLegacyIconKey = "beewi_icon_index";
  static const String _prefTutorialDoneKey = "beewi_tutorial_done";

  List<PlugConfig> _plugs = [];
  int _activeIndex = 0;

  bool _showTutorial = false;
  bool _prefsLoaded = false;

  BluetoothDevice? device;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  BluetoothCharacteristic? charRelay;
  BluetoothCharacteristic? charLed;
  BluetoothCharacteristic? charTime;
  BluetoothCharacteristic? charMode;
  BluetoothCharacteristic? charSlots;
  BluetoothCharacteristic? charHistory;

  bool isConnected = false;
  bool isConnecting = false;
  bool isPlugOn = false;
  bool isLedOn = true;
  int? _rssi;
  int activeMode = 0; // 0 = Manuel, 2 = Horaire
  int _heroPage = 0;
  String? lastSyncText;

  // Suivi énergétique SmartMeter (direct + historique 24h)
  SmartMeterReading? _meterReading;
  bool _isMeasuringPower = false;
  List<int> _hourlyHistory = [];
  bool _isLoadingHistory = false;

  // Horloge & signal
  late Timer _clockTimer;
  Timer? _rssiTimer;
  DateTime _now = DateTime.now();

  // Minuteur rapide
  Timer? _countdownTimer;
  DateTime? _countdownEnd;
  bool _countdownTargetOn = false;
  Duration _countdownRemaining = Duration.zero;

  // Multi-plages horaires (jusqu'à 14)
  List<ScheduleSlot> _slots = [
    const ScheduleSlot(
      start: TimeOfDay(hour: 17, minute: 0),
      end: TimeOfDay(hour: 23, minute: 0),
      days: [true, true, true, true, true, true, true],
    ),
  ];

  final List<String> dayShortLabels = ["L", "M", "M", "J", "V", "S", "D"];

  PlugConfig get _activePlug {
    if (_plugs.isEmpty) {
      return const PlugConfig(
        id: 'empty',
        name: "Prise connectée",
        group: "Ma maison",
        colorIndex: 0,
        iconIndex: 0,
        mac: "",
      );
    }
    return _plugs[_activeIndex.clamp(0, _plugs.length - 1)];
  }

  @override
  void initState() {
    super.initState();
    _initApp();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clockTimer.cancel();
    _rssiTimer?.cancel();
    _countdownTimer?.cancel();
    _connSub?.cancel();
    _heroController.dispose();
    device?.disconnect();
    super.dispose();
  }

  String _two(int n) => n.toString().padLeft(2, '0');
  String _formatTime(TimeOfDay t) => "${_two(t.hour)}:${_two(t.minute)}";

  String _formatCountdown(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 86400);
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    if (h > 0) return "${h}h ${_two(m)}m ${_two(s)}s";
    return "${_two(m)}:${_two(s)}";
  }

  Future<void> _initApp() async {
    final prefs = await SharedPreferences.getInstance();
    final tutorialDone = prefs.getBool(_prefTutorialDoneKey) ?? false;
    final plugsJson = prefs.getString(_prefPlugsJsonKey);
    final savedActiveId = prefs.getString(_prefActivePlugIdKey);

    List<PlugConfig> loaded = [];
    if (plugsJson != null && plugsJson.isNotEmpty) {
      try {
        final rawList = jsonDecode(plugsJson) as List<dynamic>;
        loaded = rawList
            .whereType<Map<String, dynamic>>()
            .map(PlugConfig.fromJson)
            .toList();
      } catch (_) {}
    } else {
      final legacyMac = MacAddressInputFormatter.formatString(
        prefs.getString(_prefLegacyMacKey) ?? "",
      );
      if (BeewiBle.macRegex.hasMatch(legacyMac)) {
        loaded.add(
          PlugConfig(
            id: "legacy_1",
            name: prefs.getString(_prefLegacyNameKey) ?? "Prise connectée",
            group: prefs.getString(_prefLegacyGroupKey) ?? "Ma maison",
            colorIndex: (prefs.getInt(_prefLegacyColorKey) ?? 0)
                .clamp(0, BeewiColors.swatches.length - 1),
            iconIndex: (prefs.getInt(_prefLegacyIconKey) ?? 0)
                .clamp(0, PlugConfig.icons.length - 1),
            mac: legacyMac,
          ),
        );
      }
    }

    int activeIdx = 0;
    if (savedActiveId != null && loaded.isNotEmpty) {
      final idx = loaded.indexWhere((p) => p.id == savedActiveId);
      if (idx >= 0) activeIdx = idx;
    }

    if (!mounted) return;
    setState(() {
      _plugs = loaded;
      _activeIndex = activeIdx;
      _showTutorial = !tutorialDone;
      _prefsLoaded = true;
    });

    if (loaded.isNotEmpty) {
      await _persistPlugs();
    }

    if (tutorialDone &&
        _plugs.isNotEmpty &&
        BeewiBle.macRegex.hasMatch(_activePlug.mac)) {
      await connectPlug(silent: true);
    }
  }

  Future<void> _persistPlugs() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(_plugs.map((p) => p.toJson()).toList());
    await prefs.setString(_prefPlugsJsonKey, encoded);
    if (_plugs.isNotEmpty) {
      await prefs.setString(_prefActivePlugIdKey, _activePlug.id);
    } else {
      await prefs.remove(_prefActivePlugIdKey);
    }
  }

  Future<void> _completeTutorial() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefTutorialDoneKey, true);
    if (!mounted) return;
    setState(() => _showTutorial = false);

    if (_plugs.isNotEmpty &&
        BeewiBle.macRegex.hasMatch(_activePlug.mac) &&
        !isConnected) {
      await connectPlug(silent: true);
    }
  }

  Future<void> _selectPlug(int index) async {
    if (index < 0 || index >= _plugs.length) return;
    if (index == _activeIndex && isConnected) return;

    HapticFeedback.selectionClick();
    if (isConnected || isConnecting) {
      await disconnectPlug();
    }
    if (!mounted) return;
    setState(() {
      _activeIndex = index;
      lastSyncText = null;
      _meterReading = null;
      _hourlyHistory = [];
      activeMode = 0;
      isPlugOn = false;
      _slots = [
        const ScheduleSlot(
          start: TimeOfDay(hour: 17, minute: 0),
          end: TimeOfDay(hour: 23, minute: 0),
          days: [true, true, true, true, true, true, true],
        ),
      ];
    });
    await _persistPlugs();
    await connectPlug();
  }

  Future<void> _openAddObject() async {
    final added = await Navigator.of(context).push<PlugConfig>(
      MaterialPageRoute(
        builder: (_) => AddObjectPage(existingCount: _plugs.length),
      ),
    );
    if (added == null || !mounted) return;

    final existingIdx = _plugs.indexWhere((p) => p.mac == added.mac);
    if (existingIdx >= 0) {
      setState(() => _plugs[existingIdx] = added);
      await _persistPlugs();
      await _selectPlug(existingIdx);
      return;
    }

    setState(() => _plugs.add(added));
    await _persistPlugs();
    await _selectPlug(_plugs.length - 1);
  }

  Future<void> _openPersonalizeActive({bool allowScan = false}) async {
    if (_plugs.isEmpty) {
      await _openAddObject();
      return;
    }

    final current = _activePlug;
    final result = await Navigator.of(context).push<PlugEditResult>(
      MaterialPageRoute(
        builder: (_) => PersonalizePlugPage(
          initialConfig: current,
          allowBluetoothScan: allowScan,
          canDelete: true,
        ),
      ),
    );
    if (result == null || !mounted) return;

    if (result.deleted) {
      if (isConnected || isConnecting) await disconnectPlug();
      if (!mounted) return;
      setState(() {
        _plugs.removeAt(_activeIndex);
        _meterReading = null;
        _hourlyHistory = [];
        if (_activeIndex >= _plugs.length) {
          _activeIndex = _plugs.isEmpty ? 0 : _plugs.length - 1;
        }
      });
      await _persistPlugs();
      if (mounted) {
        showTopBanner(context, "Prise supprimée.");
      }
      if (_plugs.isNotEmpty) {
        await connectPlug(silent: true);
      }
      return;
    }

    final updated = result.config;
    if (updated == null) return;
    final macChanged = updated.mac != current.mac;

    setState(() => _plugs[_activeIndex] = updated);
    await _persistPlugs();

    if (macChanged) {
      _meterReading = null;
      _hourlyHistory = [];
      if (isConnected || isConnecting) await disconnectPlug();
      await connectPlug();
    } else if (!isConnected && BeewiBle.macRegex.hasMatch(updated.mac)) {
      await connectPlug();
    }
  }

  void _startRssiPolling() {
    _rssiTimer?.cancel();
    _readRssiOnce();
    _rssiTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _readRssiOnce(),
    );
  }

  Future<void> _readRssiOnce() async {
    if (!isConnected || device == null) return;
    try {
      final val = await device!.readRssi();
      if (mounted) setState(() => _rssi = val);
    } catch (_) {}
  }

  /// Lit les 48 octets (24 × Int16) de l'historique 24h SmartMeter
  Future<bool> readPowerHistory({bool silent = false}) async {
    if (charHistory == null) return false;
    if (mounted) setState(() => _isLoadingHistory = true);
    try {
      final raw = await charHistory!.read();
      final count = (raw.length ~/ 2).clamp(0, 24);
      if (count == 0) {
        if (mounted) setState(() => _isLoadingHistory = false);
        return false;
      }
      final bd = ByteData.sublistView(Uint8List.fromList(raw));
      final values = List<int>.generate(count, (i) {
        final v = bd.getInt16(i * 2, Endian.little);
        return v < 0 ? 0 : v;
      });
      if (!mounted) return true;
      setState(() {
        _hourlyHistory = values;
        _isLoadingHistory = false;
      });
      if (!silent) {
        HapticFeedback.lightImpact();
        showTopBanner(
          context,
          "Historique 24h mis à jour.",
          icon: Icons.bar_chart_rounded,
        );
      }
      return true;
    } catch (e) {
      if (mounted) setState(() => _isLoadingHistory = false);
      if (!silent && mounted) {
        showTopBanner(context, "Erreur lecture historique : $e", isError: true);
      }
      return false;
    }
  }

  /// Mesure SmartMeter : lit la trame de publicité BLE (W & Wh) puis reconnecte
  Future<void> measureConsumption() async {
    if (_plugs.isEmpty || _isMeasuringPower) return;
    final targetMac = _activePlug.mac;
    if (!BeewiBle.macRegex.hasMatch(targetMac)) return;

    final btReady = await ensureBluetoothOn(context);
    if (!btReady || !mounted) return;

    HapticFeedback.selectionClick();
    final wasConnected = isConnected;

    setState(() => _isMeasuringPower = true);

    if (wasConnected) {
      await disconnectPlug();
      await Future.delayed(const Duration(milliseconds: 350));
    }

    SmartMeterReading? captured;
    StreamSubscription<List<ScanResult>>? sub;
    final completer = Completer<void>();

    sub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        final mac = MacAddressInputFormatter.formatString(r.device.remoteId.str);
        if (mac == targetMac) {
          final parsed = SmartMeterReading.fromAdvertisement(
            r.advertisementData,
          );
          if (parsed != null && parsed.hasEnergyData) {
            captured = parsed;
            if (!completer.isCompleted) completer.complete();
            break;
          }
        }
      }
    });

    try {
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 4));
      await completer.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () {},
      );
    } catch (_) {
    } finally {
      await sub.cancel();
      await FlutterBluePlus.stopScan().catchError((_) {});
    }

    if (mounted) {
      setState(() {
        _isMeasuringPower = false;
        if (captured != null) {
          _meterReading = captured;
          if (captured!.onOff != null) isPlugOn = captured!.onOff!;
        }
      });
    }

    if (wasConnected && mounted) {
      await connectPlug(silent: true);
    }

    if (!mounted) return;
    if (captured != null) {
      HapticFeedback.lightImpact();
      showTopBanner(
        context,
        "Mesure : ${captured!.formattedPower} • ${captured!.formattedCumulated}",
        icon: Icons.bolt_rounded,
      );
    } else {
      showTopBanner(
        context,
        "Aucune donnée de consommation reçue (modèle non SmartMeter ou hors portée).",
        isError: true,
      );
    }
  }

  /// Panneau détaillé : puissance en direct + graphique d'historique 24h
  Future<void> _openEnergySheet() async {
    int? selectedHour;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final r = _meterReading;
            final timeStr = r != null
                ? "Mesuré à ${_two(r.timestamp.hour)}:${_two(r.timestamp.minute)}:${_two(r.timestamp.second)}"
                : "Appuyez sur Mesurer pour lire la puissance en direct";

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: BeewiColors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const BeewiSectionHeader(
                    icon: Icons.bolt_rounded,
                    title: "Suivi énergétique",
                  ),
                  const SizedBox(height: 6),
                  Text(
                    timeStr,
                    style: const TextStyle(
                      fontSize: 12,
                      color: BeewiColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: BeewiColors.background,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: BeewiColors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                "Puissance instantanée",
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: BeewiColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                r?.formattedPower ?? "-- W",
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  color: BeewiColors.navy,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: BeewiColors.background,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: BeewiColors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                "Index cumulé",
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: BeewiColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                r?.formattedCumulated ?? "-- Wh",
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  color: BeewiColors.navy,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_hourlyHistory.isNotEmpty) ...[
                    PowerHistoryChart(
                      hourlyValues: _hourlyHistory,
                      selectedHour: selectedHour,
                      onSelectHour: (h) => setSheetState(() => selectedHour = h),
                    ),
                    const SizedBox(height: 12),
                  ] else if (charHistory != null) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: BeewiColors.background,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: BeewiColors.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.bar_chart_rounded,
                            color: BeewiColors.navy,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              "Historique 24h disponible sur cette prise.",
                              style: TextStyle(
                                fontSize: 12.5,
                                color: BeewiColors.navy,
                              ),
                            ),
                          ),
                          if (_isLoadingHistory)
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: BeewiColors.magenta,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (isConnected && charHistory != null) ...[
                    BeewiOutlinedButton(
                      label: _isLoadingHistory
                          ? "Chargement de l'historique..."
                          : "Actualiser l'historique 24h",
                      minWidth: double.infinity,
                      height: 42,
                      onPressed: _isLoadingHistory
                          ? null
                          : () async {
                              await readPowerHistory();
                              if (ctx.mounted) setSheetState(() {});
                            },
                    ),
                    const SizedBox(height: 10),
                  ],
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: BeewiColors.magenta,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      onPressed: _isMeasuringPower
                          ? null
                          : () {
                              Navigator.of(ctx).pop();
                              measureConsumption();
                            },
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                      label: const Text(
                        "Mesurer la puissance en direct",
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: BeewiColors.navy,
                        size: 26,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// Connexion Bluetooth + lecture plages horaires + historique 24h + sync horloge
  Future<void> connectPlug({bool silent = false}) async {
    if (_plugs.isEmpty) {
      if (!silent) {
        showTopBanner(
          context,
          "Aucune prise configurée. Ajoutez votre première prise.",
          isError: true,
        );
      }
      return;
    }

    final targetMac = _activePlug.mac;
    if (!BeewiBle.macRegex.hasMatch(targetMac)) {
      if (!silent) {
        showTopBanner(
          context,
          "Adresse MAC invalide pour ${_activePlug.name}.",
          isError: true,
        );
      }
      return;
    }

    final btReady = await ensureBluetoothOn(context, silent: silent);
    if (!btReady || !mounted) return;

    setState(() => isConnecting = true);

    try {
      await _connSub?.cancel();
      _rssiTimer?.cancel();
      charRelay = null;
      charLed = null;
      charTime = null;
      charMode = null;
      charSlots = null;
      charHistory = null;

      device = BluetoothDevice.fromId(targetMac);
      await device!.connect(autoConnect: false);
      try {
        await device!.requestMtu(128);
      } catch (_) {}

      _connSub = device!.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected &&
            isConnected &&
            mounted) {
          _rssiTimer?.cancel();
          _cancelCountdown(silent: true);
          setState(() {
            isConnected = false;
            isConnecting = false;
            _rssi = null;
            charRelay = null;
            charLed = null;
            charTime = null;
            charMode = null;
            charSlots = null;
            charHistory = null;
          });
          showTopBanner(context, "Connexion Bluetooth perdue.", isError: true);
        }
      });

      final services = await device!.discoverServices();
      for (final s in services) {
        for (final c in s.characteristics) {
          final id = c.uuid.toString().toLowerCase();
          if (id == BeewiBle.uuidRelay) charRelay = c;
          if (id == BeewiBle.uuidLed) charLed = c;
          if (id == BeewiBle.uuidLocalTime) charTime = c;
          if (id == BeewiBle.uuidProfileMode) charMode = c;
          if (id == BeewiBle.uuidTimeSlots) charSlots = c;
          if (id == BeewiBle.uuidPowerHistory) charHistory = c;
        }
      }

      if (charRelay == null) {
        await _connSub?.cancel();
        await device?.disconnect();
        if (!mounted) return;
        setState(() {
          isConnecting = false;
          isConnected = false;
        });
        if (!silent) {
          showTopBanner(
            context,
            "Prise non reconnue sur cette adresse MAC.",
            isError: true,
          );
        }
        return;
      }

      try {
        final val = await charRelay!.read();
        if (val.isNotEmpty) isPlugOn = val[0] == 1;
      } catch (_) {}

      if (charLed != null) {
        try {
          final ledVal = await charLed!.read();
          if (ledVal.isNotEmpty) isLedOn = ledVal[0] == 1;
        } catch (_) {}
      }

      if (charMode != null) {
        try {
          final modeVal = await charMode!.read();
          if (modeVal.isNotEmpty) activeMode = modeVal[0];
        } catch (_) {}
      }

      if (charSlots != null) {
        try {
          final slotVal = await charSlots!.read();
          if (slotVal.length >= 6) {
            final count = slotVal[1].clamp(0, BeewiBle.maxTimeSlots);
            final parsed = <ScheduleSlot>[];
            for (int i = 0; i < count; i++) {
              final offset = 2 + i * 4;
              if (offset + 3 >= slotVal.length) break;
              final startIdx = slotVal[offset];
              final daysMask = slotVal[offset + 1] & 0x7F;
              final endIdx = slotVal[offset + 2];
              if (startIdx <= 143 && endIdx <= 143 && daysMask != 0) {
                parsed.add(
                  ScheduleSlot(
                    start: TimeOfDay(
                      hour: (startIdx * 10) ~/ 60,
                      minute: (startIdx * 10) % 60,
                    ),
                    end: TimeOfDay(
                      hour: (endIdx * 10) ~/ 60,
                      minute: (endIdx * 10) % 60,
                    ),
                    days: List.generate(7, (d) => (daysMask & (1 << d)) != 0),
                  ),
                );
              }
            }
            if (parsed.isNotEmpty) {
              _slots = parsed;
            }
          }
        } catch (_) {}
      }

      await syncClock(silent: true);
      if (charHistory != null) {
        await readPowerHistory(silent: true);
      }

      if (!mounted) return;
      setState(() {
        isConnected = true;
        isConnecting = false;
      });
      _startRssiPolling();
      if (!silent) {
        HapticFeedback.lightImpact();
        showTopBanner(
          context,
          "Connecté à ${_activePlug.name} (horloge synchronisée)",
          icon: Icons.bluetooth_connected_rounded,
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isConnected = false;
        isConnecting = false;
      });
      if (!silent) {
        showTopBanner(
          context,
          "Impossible de se connecter à ${_activePlug.name}.",
          isError: true,
        );
      }
    }
  }

  Future<void> disconnectPlug() async {
    _rssiTimer?.cancel();
    _cancelCountdown(silent: true);
    await _connSub?.cancel();
    try {
      await device?.disconnect();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      isConnected = false;
      isConnecting = false;
      _rssi = null;
      charRelay = null;
      charLed = null;
      charTime = null;
      charMode = null;
      charSlots = null;
      charHistory = null;
    });
  }

  Future<void> togglePlug(bool value) async {
    if (charRelay == null) return;
    try {
      await charRelay!.write([value ? 1 : 0]);
      if (!mounted) return;
      setState(() => isPlugOn = value);
    } catch (e) {
      showTopBanner(context, "Erreur ON/OFF : $e", isError: true);
    }
  }

  Future<void> toggleLed(bool value) async {
    if (charLed == null) return;
    try {
      await charLed!.write([value ? 1 : 0]);
      if (!mounted) return;
      setState(() => isLedOn = value);
      showTopBanner(
        context,
        value
            ? "Voyant lumineux activé."
            : "Voyant lumineux éteint (mode nuit).",
      );
    } catch (e) {
      showTopBanner(context, "Erreur voyant LED : $e", isError: true);
    }
  }

  Future<void> syncClock({bool silent = false}) async {
    if (charTime == null) return;
    try {
      final now = DateTime.now();
      final formatted =
          "${_two(now.year % 100)}${_two(now.month)}${_two(now.day)}"
          "${_two(now.hour)}${_two(now.minute)}${_two(now.second)}";

      await charTime!.write(ascii.encode(formatted));
      if (!mounted) return;
      setState(() {
        lastSyncText = "Sync auto ${_two(now.hour)}:${_two(now.minute)}";
      });
      if (!silent) {
        showTopBanner(
          context,
          "Horloge synchronisée (${_two(now.hour)}:${_two(now.minute)})",
        );
      }
    } catch (e) {
      if (!silent) {
        showTopBanner(context, "Erreur horloge : $e", isError: true);
      }
    }
  }

  void _startCountdown(Duration duration, {required bool targetOn}) {
    if (!isConnected) return;
    _countdownTimer?.cancel();
    final end = DateTime.now().add(duration);
    HapticFeedback.mediumImpact();

    setState(() {
      _countdownEnd = end;
      _countdownTargetOn = targetOn;
      _countdownRemaining = duration;
    });

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) async {
      if (!mounted || _countdownEnd == null) {
        t.cancel();
        return;
      }
      final diff = _countdownEnd!.difference(DateTime.now());
      if (diff.inSeconds <= 0) {
        t.cancel();
        final turnOn = _countdownTargetOn;
        setState(() {
          _countdownEnd = null;
          _countdownRemaining = Duration.zero;
        });
        await togglePlug(turnOn);
        HapticFeedback.mediumImpact();
        if (mounted) {
          showTopBanner(
            context,
            turnOn
                ? "Minuteur terminé : ${_activePlug.name} allumée."
                : "Minuteur terminé : ${_activePlug.name} éteinte.",
            icon: Icons.timer_off_rounded,
          );
        }
      } else {
        setState(() => _countdownRemaining = diff);
      }
    });

    final minutes = duration.inMinutes;
    final label = minutes >= 60 ? "${minutes ~/ 60} h" : "$minutes min";
    showTopBanner(
      context,
      targetOn
          ? "Allumage programmé dans $label."
          : "Extinction programmée dans $label.",
      icon: Icons.timer_rounded,
    );
  }

  void _cancelCountdown({bool silent = false}) {
    _countdownTimer?.cancel();
    if (_countdownEnd == null) return;
    setState(() {
      _countdownEnd = null;
      _countdownRemaining = Duration.zero;
    });
    if (!silent) {
      HapticFeedback.lightImpact();
      showTopBanner(context, "Minuteur annulé.");
    }
  }

  Future<void> _openQuickTimerSheet() async {
    if (!isConnected) {
      showTopBanner(
        context,
        "Connectez la prise pour lancer un minuteur.",
        isError: true,
      );
      return;
    }

    bool targetOn = !isPlugOn;
    const presets = [
      Duration(minutes: 15),
      Duration(minutes: 30),
      Duration(hours: 1),
      Duration(hours: 2),
    ];
    const presetLabels = ["15 min", "30 min", "1 heure", "2 heures"];

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: BeewiColors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const BeewiSectionHeader(
                    icon: Icons.timer_outlined,
                    title: "Minuteur rapide",
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text("Éteindre dans")),
                          selected: !targetOn,
                          selectedColor: BeewiColors.navy,
                          labelStyle: TextStyle(
                            color: !targetOn ? Colors.white : BeewiColors.navy,
                            fontWeight: FontWeight.w600,
                          ),
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setSheetState(() => targetOn = false);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text("Allumer dans")),
                          selected: targetOn,
                          selectedColor: BeewiColors.navy,
                          labelStyle: TextStyle(
                            color: targetOn ? Colors.white : BeewiColors.navy,
                            fontWeight: FontWeight.w600,
                          ),
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setSheetState(() => targetOn = true);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: 2,
                    childAspectRatio: 2.6,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    children: List.generate(presets.length, (i) {
                      return BeewiOutlinedButton(
                        label: presetLabels[i],
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _startCountdown(presets[i], targetOn: targetOn);
                        },
                      );
                    }),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    "Gardez le téléphone à portée Bluetooth jusqu'à la fin du décompte.",
                    style: TextStyle(
                      fontSize: 11.5,
                      color: BeewiColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: BeewiColors.navy,
                        size: 28,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<bool> sendSchedules(List<ScheduleSlot> slotsToSend) async {
    if (charSlots == null) return false;

    final validSlots = slotsToSend
        .where((s) => s.daysMask != 0)
        .take(BeewiBle.maxTimeSlots)
        .toList();

    if (validSlots.isEmpty) {
      showTopBanner(
        context,
        "Ajoutez au moins une plage horaire avec un jour actif.",
        isError: true,
      );
      return false;
    }

    try {
      final buffer = List.filled(58, 0);
      buffer[0] = 2; // TimeSlotMode.Time
      buffer[1] = validSlots.length;

      for (int i = 0; i < validSlots.length; i++) {
        final s = validSlots[i];
        final flagsByte = s.daysMask | 0x80;
        final offset = 2 + i * 4;
        buffer[offset] = s.startByte;
        buffer[offset + 1] = flagsByte;
        buffer[offset + 2] = s.endByte;
        buffer[offset + 3] = flagsByte;
      }

      await charSlots!.write(buffer, allowLongWrite: true);
      if (charMode != null) await charMode!.write([2]);
      HapticFeedback.mediumImpact();

      if (!mounted) return true;
      setState(() {
        _slots = validSlots;
        activeMode = 2;
      });
      final label = validSlots.length == 1
          ? "1 plage horaire enregistrée et activée !"
          : "${validSlots.length} plages horaires enregistrées et activées !";
      showTopBanner(context, label);
      return true;
    } catch (e) {
      showTopBanner(context, "Erreur calendrier : $e", isError: true);
      return false;
    }
  }

  Future<void> disableSchedule() async {
    if (charMode == null) return;
    try {
      await charMode!.write([0]);
      if (!mounted) return;
      setState(() => activeMode = 0);
      showTopBanner(context, "Programmation désactivée (mode manuel).");
    } catch (e) {
      showTopBanner(context, "Erreur : $e", isError: true);
    }
  }

  Future<ScheduleSlot?> _editSingleSlotDialog(ScheduleSlot initial) async {
    TimeOfDay tempStart = initial.start;
    TimeOfDay tempEnd = initial.end;
    List<bool> tempDays = List<bool>.from(initial.days);

    return showDialog<ScheduleSlot>(
      context: context,
      barrierColor: const Color.fromRGBO(35, 38, 77, 0.45),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            return Dialog(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              insetPadding: const EdgeInsets.symmetric(horizontal: 20),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const BeewiSectionHeader(
                      icon: Icons.schedule_rounded,
                      title: "Plage horaire",
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: List.generate(7, (i) {
                        final active = tempDays[i];
                        return GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setDlgState(() => tempDays[i] = !tempDays[i]);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            width: 34,
                            height: 34,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: active ? BeewiColors.navy : Colors.white,
                              border: Border.all(
                                color: active
                                    ? BeewiColors.navy
                                    : BeewiColors.border,
                              ),
                            ),
                            child: Text(
                              dayShortLabels[i],
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: active
                                    ? Colors.white
                                    : BeewiColors.textSecondary,
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final t = await showTimePicker(
                                context: ctx,
                                initialTime: tempStart,
                                builder: (c, child) => MediaQuery(
                                  data: MediaQuery.of(c)
                                      .copyWith(alwaysUse24HourFormat: true),
                                  child: child!,
                                ),
                              );
                              if (t != null) setDlgState(() => tempStart = t);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: const BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color: BeewiColors.border,
                                    width: 1.3,
                                  ),
                                ),
                              ),
                              child: Column(
                                children: [
                                  const Text(
                                    "Allumage",
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: BeewiColors.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    _formatTime(tempStart),
                                    style: const TextStyle(
                                      fontSize: 21,
                                      fontWeight: FontWeight.w700,
                                      color: BeewiColors.navy,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Icon(
                            Icons.arrow_forward_rounded,
                            color: BeewiColors.magenta,
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final t = await showTimePicker(
                                context: ctx,
                                initialTime: tempEnd,
                                builder: (c, child) => MediaQuery(
                                  data: MediaQuery.of(c)
                                      .copyWith(alwaysUse24HourFormat: true),
                                  child: child!,
                                ),
                              );
                              if (t != null) setDlgState(() => tempEnd = t);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: const BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color: BeewiColors.border,
                                    width: 1.3,
                                  ),
                                ),
                              ),
                              child: Column(
                                children: [
                                  const Text(
                                    "Extinction",
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: BeewiColors.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    _formatTime(tempEnd),
                                    style: const TextStyle(
                                      fontSize: 21,
                                      fontWeight: FontWeight.w700,
                                      color: BeewiColors.navy,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      "Précision matérielle : arrondi par pas de 10 min.",
                      style: TextStyle(
                        fontSize: 11,
                        color: BeewiColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text("Annuler"),
                        ),
                        const SizedBox(width: 8),
                        BeewiOutlinedButton(
                          label: "OK",
                          height: 38,
                          onPressed: () {
                            if (!tempDays.any((d) => d)) return;
                            Navigator.of(ctx).pop(
                              ScheduleSlot(
                                start: tempStart,
                                end: tempEnd,
                                days: tempDays,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openScheduleSheet() async {
    List<ScheduleSlot> draftSlots = _slots.map((s) => s.copyWith()).toList();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            void applyScenario(List<ScheduleSlot> preset) {
              HapticFeedback.selectionClick();
              setSheetState(() => draftSlots = preset);
            }

            return DraggableScrollableSheet(
              initialChildSize: 0.78,
              minChildSize: 0.5,
              maxChildSize: 0.92,
              expand: false,
              builder: (ctx, scrollCtrl) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(22, 14, 22, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: BeewiColors.border,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const BeewiSectionHeader(
                            icon: Icons.calendar_month_rounded,
                            title: "Programmation",
                          ),
                          Text(
                            "${draftSlots.length}/${BeewiBle.maxTimeSlots} plages",
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: BeewiColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      ScheduleTimelineBar(slots: draftSlots),
                      const SizedBox(height: 14),
                      const Text(
                        "Scénarios rapides",
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: BeewiColors.navy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _buildScenarioChip(
                              icon: Icons.wb_twilight_rounded,
                              label: "Réveil café",
                              onTap: () => applyScenario(const [
                                ScheduleSlot(
                                  start: TimeOfDay(hour: 7, minute: 0),
                                  end: TimeOfDay(hour: 8, minute: 30),
                                  days: [
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                    false,
                                    false,
                                  ],
                                ),
                              ]),
                            ),
                            const SizedBox(width: 8),
                            _buildScenarioChip(
                              icon: Icons.nights_stay_rounded,
                              label: "Soirée salon",
                              onTap: () => applyScenario(const [
                                ScheduleSlot(
                                  start: TimeOfDay(hour: 18, minute: 0),
                                  end: TimeOfDay(hour: 23, minute: 0),
                                  days: [
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                  ],
                                ),
                              ]),
                            ),
                            const SizedBox(width: 8),
                            _buildScenarioChip(
                              icon: Icons.flight_takeoff_rounded,
                              label: "Présence",
                              onTap: () => applyScenario(const [
                                ScheduleSlot(
                                  start: TimeOfDay(hour: 7, minute: 30),
                                  end: TimeOfDay(hour: 8, minute: 30),
                                  days: [
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                  ],
                                ),
                                ScheduleSlot(
                                  start: TimeOfDay(hour: 19, minute: 0),
                                  end: TimeOfDay(hour: 22, minute: 30),
                                  days: [
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                    true,
                                  ],
                                ),
                              ]),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Expanded(
                        child: ListView.separated(
                          controller: scrollCtrl,
                          itemCount: draftSlots.length +
                              (draftSlots.length < BeewiBle.maxTimeSlots
                                  ? 1
                                  : 0),
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (ctx, i) {
                            if (i == draftSlots.length) {
                              return BeewiOutlinedButton(
                                label: "+ Ajouter une plage horaire",
                                minWidth: double.infinity,
                                height: 42,
                                onPressed: () async {
                                  final created = await _editSingleSlotDialog(
                                    const ScheduleSlot(
                                      start: TimeOfDay(hour: 8, minute: 0),
                                      end: TimeOfDay(hour: 12, minute: 0),
                                      days: [
                                        true,
                                        true,
                                        true,
                                        true,
                                        true,
                                        true,
                                        true,
                                      ],
                                    ),
                                  );
                                  if (created != null) {
                                    setSheetState(
                                      () => draftSlots.add(created),
                                    );
                                  }
                                },
                              );
                            }

                            final slot = draftSlots[i];
                            return InkWell(
                              onTap: () async {
                                final edited =
                                    await _editSingleSlotDialog(slot);
                                if (edited != null) {
                                  setSheetState(() => draftSlots[i] = edited);
                                }
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: BeewiColors.background,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: BeewiColors.border),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: BeewiColors.mint,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Icon(
                                        Icons.schedule_rounded,
                                        color: BeewiColors.navy,
                                        size: 18,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            slot.timeRangeLabel,
                                            style: const TextStyle(
                                              color: BeewiColors.navy,
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            slot.daysSummary,
                                            style: const TextStyle(
                                              color: BeewiColors.textSecondary,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (draftSlots.length > 1)
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          color: BeewiColors.danger,
                                          size: 20,
                                        ),
                                        onPressed: () {
                                          HapticFeedback.lightImpact();
                                          setSheetState(
                                            () => draftSlots.removeAt(i),
                                          );
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: BeewiColors.magenta,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          onPressed: isConnected
                              ? () async {
                                  final ok = await sendSchedules(draftSlots);
                                  if (ok && ctx.mounted) {
                                    Navigator.of(ctx).pop();
                                  }
                                }
                              : null,
                          child: const Text(
                            "Enregistrer la programmation",
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Center(
                        child: IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: BeewiColors.navy,
                            size: 26,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildScenarioChip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: BeewiColors.background,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: BeewiColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: BeewiColors.magenta),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: BeewiColors.navy,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlugSwitcherBar() {
    if (_plugs.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: _plugs.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          if (i == _plugs.length) {
            return InkWell(
              onTap: _openAddObject,
              borderRadius: BorderRadius.circular(22),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: BeewiColors.magenta, width: 1.2),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.add_rounded,
                      size: 18,
                      color: BeewiColors.magenta,
                    ),
                    SizedBox(width: 4),
                    Text(
                      "Ajouter",
                      style: TextStyle(
                        color: BeewiColors.navy,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          final plug = _plugs[i];
          final selected = i == _activeIndex;
          return InkWell(
            onTap: () => _selectPlug(i),
            borderRadius: BorderRadius.circular(22),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: selected ? BeewiColors.navy : Colors.white,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: selected ? BeewiColors.navy : BeewiColors.border,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: BeewiColors.swatches[plug.colorIndex],
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      PlugConfig.icons[plug.iconIndex],
                      size: 13,
                      color: BeewiColors.navy,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    plug.name,
                    style: TextStyle(
                      color: selected ? Colors.white : BeewiColors.navy,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSignalBadge() {
    if (!isConnected || _rssi == null) return const SizedBox.shrink();
    final IconData icon;
    final Color color;
    if (_rssi! >= -65) {
      icon = Icons.signal_cellular_alt_rounded;
      color = BeewiColors.olive;
    } else if (_rssi! >= -80) {
      icon = Icons.signal_cellular_alt_2_bar_rounded;
      color = BeewiColors.amber;
    } else {
      icon = Icons.signal_cellular_alt_1_bar_rounded;
      color = BeewiColors.danger;
    }
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Icon(icon, size: 15, color: color),
    );
  }

  Widget _buildHeroPage({
    required Color backgroundColor,
    required String title,
    required String subtitle,
    required VoidCallback onSettingsTap,
    Widget? decoration,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(35, 38, 77, 0.12),
              blurRadius: 10,
              offset: Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            if (decoration != null) decoration,
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: Color(0xFFE9EEF5),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: 42,
                    height: 3.5,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: IconButton(
                onPressed: onSettingsTap,
                icon: const Icon(
                  Icons.settings_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeviceRow({
    required Color tileColor,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required Widget trailing,
    bool activeTitle = true,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
  }) {
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: tileColor,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(icon, color: iconColor, size: 28),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: activeTitle
                          ? BeewiColors.navy
                          : BeewiColors.textSecondary,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: BeewiColors.textSecondary,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing,
          ],
        ),
      ),
    );
  }

  Widget _buildDrawer() {
    return Drawer(
      backgroundColor: Colors.white,
      child: Column(
        children: [
          Container(
            width: double.infinity,
            color: BeewiColors.navy,
            padding: const EdgeInsets.fromLTRB(20, 48, 20, 26),
            child: const Center(
              child: BeewiBrandLogo(onDark: true, iconSize: 56),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                if (_plugs.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 14, 16, 6),
                    child: Text(
                      "MES PRISES",
                      style: TextStyle(
                        color: BeewiColors.textSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  ...List.generate(_plugs.length, (i) {
                    final p = _plugs[i];
                    final selected = i == _activeIndex;
                    return ListTile(
                      dense: true,
                      leading: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: BeewiColors.swatches[p.colorIndex],
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(
                          PlugConfig.icons[p.iconIndex],
                          size: 18,
                          color: BeewiColors.navy,
                        ),
                      ),
                      title: Text(
                        p.name,
                        style: TextStyle(
                          color: BeewiColors.navy,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      subtitle: Text(
                        p.group,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      trailing: selected
                          ? Icon(
                              Icons.check_circle_rounded,
                              color: isConnected
                                  ? BeewiColors.magenta
                                  : BeewiColors.navy,
                              size: 20,
                            )
                          : null,
                      onTap: () {
                        Navigator.of(context).pop();
                        _selectPlug(i);
                      },
                    );
                  }),
                  const Divider(color: BeewiColors.border, height: 12),
                ],
                ListTile(
                  leading: const Icon(
                    Icons.add_circle_outline_rounded,
                    color: BeewiColors.magenta,
                  ),
                  title: const Text(
                    "Ajouter une prise",
                    style: TextStyle(color: BeewiColors.navy),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: BeewiColors.magenta,
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    _openAddObject();
                  },
                ),
                if (_plugs.isNotEmpty)
                  ListTile(
                    leading: const Icon(
                      Icons.tune_rounded,
                      color: BeewiColors.navy,
                    ),
                    title: const Text(
                      "Personnaliser la prise active",
                      style: TextStyle(color: BeewiColors.navy),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      _openPersonalizeActive(allowScan: true);
                    },
                  ),
                ListTile(
                  leading: const Icon(
                    Icons.help_outline_rounded,
                    color: BeewiColors.magenta,
                  ),
                  title: const Text(
                    "Didacticiel",
                    style: TextStyle(color: BeewiColors.navy),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    setState(() => _showTutorial = true);
                  },
                ),
                if (_plugs.isNotEmpty) ...[
                  const Divider(color: BeewiColors.border, height: 1),
                  ListTile(
                    leading: Icon(
                      isConnected
                          ? Icons.link_off_rounded
                          : Icons.bluetooth_rounded,
                      color: isConnected
                          ? BeewiColors.danger
                          : BeewiColors.magenta,
                    ),
                    title: Text(
                      isConnected
                          ? "Déconnecter la prise"
                          : "Connecter la prise",
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      if (isConnected) {
                        disconnectPlug();
                      } else {
                        connectPlug();
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
            decoration: const BoxDecoration(
              color: BeewiColors.background,
              border: Border(top: BorderSide(color: BeewiColors.border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isConnected ? "● Prise connectée" : "● Prise hors ligne",
                  style: TextStyle(
                    color: isConnected
                        ? BeewiColors.magenta
                        : BeewiColors.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_plugs.isNotEmpty && _activePlug.mac.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    "MAC : ${_activePlug.mac}",
                    style: const TextStyle(
                      color: BeewiColors.navy,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMagentaActionButton({
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
    bool showSpinner = false,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: BeewiColors.magenta,
          foregroundColor: Colors.white,
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 20),
        ),
        onPressed: onPressed,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
            ),
            showSpinner
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(icon, size: 24),
          ],
        ),
      ),
    );
  }

  String _formatHistoryTotal(List<int> values) {
    final total = values.fold<int>(0, (sum, v) => sum + v);
    if (total >= 1000) return "${(total / 1000.0).toStringAsFixed(2)} kWh";
    return "$total Wh";
  }

  @override
  Widget build(BuildContext context) {
    if (!_prefsLoaded) {
      return const Scaffold(
        backgroundColor: BeewiColors.navy,
        body: Center(child: BeewiBrandLogo(onDark: true, iconSize: 64)),
      );
    }

    if (_showTutorial) {
      return OnboardingTutorialPage(onComplete: _completeTutorial);
    }

    final hasPlugs = _plugs.isNotEmpty;
    final plug = _activePlug;
    final plugColor = BeewiColors.swatches[plug.colorIndex];
    final hasActiveTimer = _countdownEnd != null;
    final hasEnergy = _meterReading != null && _meterReading!.hasEnergyData;
    final hasHistory = _hourlyHistory.isNotEmpty;

    final scheduleSubtitle = activeMode == 2
        ? (_slots.length == 1
            ? "${_slots.first.timeRangeLabel} • ${_slots.first.daysSummary}"
            : "${_slots.length} plages actives • Appuyez pour modifier")
        : "Désactivé (mode manuel)";

    final energySubtitle = _isMeasuringPower
        ? "Lecture en cours (scan BLE 3 s)..."
        : hasEnergy
            ? "${_meterReading!.formattedPower} • ${_meterReading!.formattedCumulated}"
            : hasHistory
                ? "Historique 24h : ${_formatHistoryTotal(_hourlyHistory)} • Voir graphique"
                : "Puissance (W), cumul (kWh) & graphique 24h";

    return Scaffold(
      key: _scaffoldKey,
      drawer: _buildDrawer(),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 16, 2),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.menu_rounded,
                      color: BeewiColors.navy,
                      size: 28,
                    ),
                    onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: BeewiColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isConnected
                                ? BeewiColors.magenta
                                : (isConnecting || _isMeasuringPower)
                                    ? BeewiColors.amber
                                    : BeewiColors.dotInactive,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _isMeasuringPower
                              ? "Mesure..."
                              : isConnected
                                  ? "Connectée"
                                  : isConnecting
                                      ? "Connexion..."
                                      : "Hors ligne",
                          style: const TextStyle(
                            color: BeewiColors.navy,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        _buildSignalBadge(),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(2, (index) {
                  final active = _heroPage == index;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: active
                          ? BeewiColors.magenta
                          : BeewiColors.dotInactive,
                    ),
                  );
                }),
              ),
            ),

            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  SizedBox(
                    height: 158,
                    child: PageView(
                      controller: _heroController,
                      onPageChanged: (i) => setState(() => _heroPage = i),
                      children: [
                        _buildHeroPage(
                          backgroundColor: BeewiColors.navy,
                          title: plug.group,
                          subtitle: isConnected
                              ? (isPlugOn
                                  ? "${plug.name} • Allumée${hasEnergy ? ' • ${_meterReading!.formattedPower}' : ''}"
                                  : "${plug.name} • Éteinte")
                              : hasPlugs
                                  ? plug.name
                                  : "Aucune prise enregistrée",
                          onSettingsTap: () =>
                              _openPersonalizeActive(allowScan: true),
                          decoration: const Positioned(
                            right: 18,
                            top: 18,
                            child: BeewiBrandLogo(
                              onDark: true,
                              iconSize: 38,
                              horizontal: true,
                            ),
                          ),
                        ),
                        _buildHeroPage(
                          backgroundColor: BeewiColors.olive,
                          title: "Programmation\nhoraire",
                          subtitle: activeMode == 2
                              ? (_slots.length == 1
                                  ? "Active • ${_slots.first.timeRangeLabel}"
                                  : "Active • ${_slots.length} plages configurées")
                              : "Appuyez sur ⚙ pour régler",
                          onSettingsTap: _openScheduleSheet,
                        ),
                      ],
                    ),
                  ),

                  if (hasPlugs) ...[
                    const SizedBox(height: 14),
                    _buildPlugSwitcherBar(),
                  ],

                  const SizedBox(height: 14),

                  if (!hasPlugs)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _buildMagentaActionButton(
                        label: "Ajouter une prise",
                        icon: Icons.add_rounded,
                        onPressed: _openAddObject,
                      ),
                    ),

                  if (hasPlugs)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        children: [
                          _buildDeviceRow(
                            tileColor: isConnected && isPlugOn
                                ? plugColor
                                : BeewiColors.tileMuted,
                            icon: PlugConfig.icons[plug.iconIndex],
                            iconColor: isConnected && isPlugOn
                                ? BeewiColors.navy
                                : BeewiColors.textSecondary,
                            title: plug.name,
                            subtitle: !isConnected
                                ? "Déconnectée • Appuyez sur Connecter"
                                : isPlugOn
                                    ? "Allumée • Appui long pour personnaliser"
                                    : "Éteinte • Appui long pour personnaliser",
                            activeTitle: isConnected,
                            trailing: BeewiToggleSwitch(
                              value: isPlugOn,
                              enabled: isConnected,
                              onChanged: togglePlug,
                            ),
                            onTap: isConnected
                                ? () {
                                    HapticFeedback.lightImpact();
                                    togglePlug(!isPlugOn);
                                  }
                                : () => _openPersonalizeActive(allowScan: true),
                            onLongPress: () {
                              HapticFeedback.mediumImpact();
                              _openPersonalizeActive(allowScan: true);
                            },
                          ),
                          _buildDeviceRow(
                            tileColor: (hasEnergy || hasHistory)
                                ? BeewiColors.amber
                                : BeewiColors.tileMuted,
                            icon: Icons.bolt_rounded,
                            iconColor: (hasEnergy || hasHistory)
                                ? BeewiColors.navy
                                : BeewiColors.textSecondary,
                            title: "Consommation",
                            subtitle: energySubtitle,
                            activeTitle: true,
                            trailing: _isMeasuringPower
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: BeewiColors.magenta,
                                    ),
                                  )
                                : BeewiOutlinedButton(
                                    label: "Mesurer",
                                    height: 32,
                                    onPressed: measureConsumption,
                                  ),
                            onTap: _openEnergySheet,
                          ),
                          _buildDeviceRow(
                            tileColor: hasActiveTimer
                                ? BeewiColors.amber
                                : BeewiColors.tileMuted,
                            icon: hasActiveTimer
                                ? Icons.timer_rounded
                                : Icons.timer_outlined,
                            iconColor: hasActiveTimer
                                ? BeewiColors.navy
                                : BeewiColors.textSecondary,
                            title: "Minuteur rapide",
                            subtitle: hasActiveTimer
                                ? "${_countdownTargetOn ? 'Allumage' : 'Extinction'} dans ${_formatCountdown(_countdownRemaining)}"
                                : "Arrêt ou démarrage auto (15m, 30m, 1h)",
                            activeTitle: isConnected,
                            trailing: hasActiveTimer
                                ? BeewiOutlinedButton(
                                    label: "Stop",
                                    height: 32,
                                    onPressed: () => _cancelCountdown(),
                                  )
                                : Icon(
                                    Icons.chevron_right_rounded,
                                    color: isConnected
                                        ? BeewiColors.magenta
                                        : BeewiColors.dotInactive,
                                  ),
                            onTap: hasActiveTimer
                                ? () => _cancelCountdown()
                                : _openQuickTimerSheet,
                          ),
                          _buildDeviceRow(
                            tileColor: BeewiColors.amber,
                            icon: Icons.schedule_rounded,
                            iconColor: BeewiColors.navy,
                            title: "Horloge interne",
                            subtitle: lastSyncText != null
                                ? "${_two(_now.hour)}:${_two(_now.minute)} • $lastSyncText"
                                : "${_two(_now.hour)}:${_two(_now.minute)} • Synchronisation auto",
                            activeTitle: isConnected,
                            trailing: Icon(
                              isConnected
                                  ? Icons.check_circle_rounded
                                  : Icons.schedule_rounded,
                              color: isConnected
                                  ? BeewiColors.olive
                                  : BeewiColors.dotInactive,
                              size: 22,
                            ),
                          ),
                          _buildDeviceRow(
                            tileColor: activeMode == 2
                                ? plugColor
                                : BeewiColors.tileMuted,
                            icon: Icons.calendar_today_outlined,
                            iconColor: activeMode == 2
                                ? BeewiColors.navy
                                : BeewiColors.textSecondary,
                            title: "Calendrier",
                            subtitle: scheduleSubtitle,
                            activeTitle: isConnected,
                            trailing: BeewiToggleSwitch(
                              value: activeMode == 2,
                              enabled: isConnected,
                              onChanged: (val) {
                                if (val) {
                                  sendSchedules(_slots);
                                } else {
                                  disableSchedule();
                                }
                              },
                            ),
                            onTap: _openScheduleSheet,
                          ),
                          if (charLed != null)
                            _buildDeviceRow(
                              tileColor: isLedOn
                                  ? BeewiColors.mint
                                  : BeewiColors.tileMuted,
                              icon: isLedOn
                                  ? Icons.light_mode_outlined
                                  : Icons.bedtime_outlined,
                              iconColor: isLedOn
                                  ? BeewiColors.navy
                                  : BeewiColors.textSecondary,
                              title: "Voyant lumineux",
                              subtitle: isLedOn
                                  ? "Allumé sur la prise"
                                  : "Éteint (mode nuit)",
                              activeTitle: isConnected,
                              trailing: BeewiToggleSwitch(
                                value: isLedOn,
                                enabled: isConnected,
                                onChanged: toggleLed,
                              ),
                              onTap: isConnected
                                  ? () {
                                      HapticFeedback.lightImpact();
                                      toggleLed(!isLedOn);
                                    }
                                  : null,
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),

            if (hasPlugs)
              Container(
                color: BeewiColors.background,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: _buildMagentaActionButton(
                  label: isConnecting
                      ? "Connexion en cours..."
                      : isConnected
                          ? "Ajouter une prise"
                          : "Connecter ${plug.name}",
                  icon:
                      isConnected ? Icons.add_rounded : Icons.bluetooth_rounded,
                  showSpinner: isConnecting,
                  onPressed: (isConnecting || _isMeasuringPower)
                      ? null
                      : isConnected
                          ? _openAddObject
                          : () => connectPlug(),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// FIN DU FICHIER lib/main.dart