import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: OtioColors.navy,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
  ));
  runApp(const OtioApp());
}

class OtioColors {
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
  static const Color swatchBg = Color(0xFFF3F4F6);
  static const Color danger = Color(0xFFC62828);
  static const Color warning = Color(0xFFD97706);

  static const List<Color> swatches = [
    Color(0xFFA8CCD4),
    Color(0xFFAEBE6B),
    Color(0xFFD8C39E),
    Color(0xFFF2CFC7),
    Color(0xFFF4B266),
  ];
}

class OtioBle {
  static const String uuidService = "a8b3ff00-4834-4051-89d0-3de95cddd318";
  static const String uuidRelay = "a8b3ff04-4834-4051-89d0-3de95cddd318";
  static const String uuidLocalTime = "a8b3fd02-4834-4051-89d0-3de95cddd318";
  static const String uuidProfileMode = "a8b3fe01-4834-4051-89d0-3de95cddd318";
  static const String uuidTimeSlots = "a8b3fe02-4834-4051-89d0-3de95cddd318";
  static final RegExp macRegex = RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$');
}

class PlugConfig {
  final String name;
  final String group;
  final int colorIndex;
  final int iconIndex;
  final String mac;

  const PlugConfig({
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
    Icons.power_settings_new_rounded,
    Icons.lightbulb_outline_rounded,
    Icons.thermostat_rounded,
    Icons.tv_rounded,
    Icons.air_rounded,
  ];

  static const List<String> iconLabels = [
    "Prise",
    "Bouton",
    "Lampe",
    "Chauffage",
    "TV",
    "Ventilation",
  ];

  PlugConfig copyWith({
    String? name,
    String? group,
    int? colorIndex,
    int? iconIndex,
    String? mac,
  }) =>
      PlugConfig(
        name: name ?? this.name,
        group: group ?? this.group,
        colorIndex: colorIndex ?? this.colorIndex,
        iconIndex: iconIndex ?? this.iconIndex,
        mac: mac ?? this.mac,
      );
}

class OtioApp extends StatelessWidget {
  const OtioApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OTIO Home',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: OtioColors.background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: OtioColors.navy,
          primary: OtioColors.navy,
          secondary: OtioColors.magenta,
          surface: OtioColors.surface,
        ),
      ),
      home: const PlugControlPage(),
    );
  }
}

class MacAddressInputFormatter extends TextInputFormatter {
  static final RegExp _prefix = RegExp(r'^MAC\s*:?\s*');
  static final RegExp _hex = RegExp(r'[0-9A-F]');

  static String formatString(String input) {
    final raw = input.toUpperCase().replaceFirst(_prefix, '');
    final buf = StringBuffer();
    for (int i = 0; i < raw.length && buf.length < 12; i++) {
      if (_hex.hasMatch(raw[i])) buf.write(raw[i]);
    }
    final h = buf.toString();
    final out = StringBuffer();
    for (int i = 0; i < h.length; i++) {
      if (i > 0 && i % 2 == 0) out.write(':');
      out.write(h[i]);
    }
    return out.toString();
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var raw = newValue.text.toUpperCase();
    var sel = newValue.selection.end.clamp(0, raw.length);
    final match = _prefix.firstMatch(raw);
    if (match != null) {
      raw = raw.substring(match.end);
      sel = (sel - match.end).clamp(0, raw.length);
    }
    final buf = StringBuffer();
    int before = 0;
    for (int i = 0; i < raw.length; i++) {
      if (_hex.hasMatch(raw[i]) && buf.length < 12) {
        buf.write(raw[i]);
        if (i < sel) before++;
      }
    }
    final h = buf.toString();
    final out = StringBuffer();
    for (int i = 0; i < h.length; i++) {
      if (i > 0 && i % 2 == 0) out.write(':');
      out.write(h[i]);
    }
    final res = out.toString();
    final cursor =
        (before > 0 ? before + (before - 1) ~/ 2 : 0).clamp(0, res.length);
    return TextEditingValue(
      text: res,
      selection: TextSelection.collapsed(offset: cursor),
    );
  }
}

class _OtioWavesPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;

  const _OtioWavesPainter({required this.color, required this.strokeWidth});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    final o = Offset(0, size.height);
    canvas.drawArc(Rect.fromCircle(center: o, radius: size.width * 0.48),
        -math.pi / 2, math.pi / 2, false, p);
    canvas.drawArc(Rect.fromCircle(center: o, radius: size.width * 0.90),
        -math.pi / 2, math.pi / 2, false, p);
  }

  @override
  bool shouldRepaint(covariant _OtioWavesPainter old) =>
      old.color != color || old.strokeWidth != strokeWidth;
}

class OtioBrandLogo extends StatelessWidget {
  final bool onDark;
  final double fontSize;

  const OtioBrandLogo({super.key, this.onDark = true, this.fontSize = 24});

  @override
  Widget build(BuildContext context) {
    final w = fontSize * 0.65;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text("otio",
                style: TextStyle(
                    color: onDark ? Colors.white : OtioColors.navy,
                    fontSize: fontSize,
                    fontWeight: FontWeight.w800,
                    height: 0.88,
                    letterSpacing: -0.6)),
            Text("home",
                style: TextStyle(
                    color: OtioColors.mint,
                    fontSize: fontSize * 0.84,
                    fontWeight: FontWeight.w700,
                    height: 0.88,
                    letterSpacing: -0.4)),
          ],
        ),
        const SizedBox(width: 2),
        Padding(
          padding: EdgeInsets.only(top: fontSize * 0.04),
          child: CustomPaint(
            size: Size(w, w),
            painter: _OtioWavesPainter(
                color: OtioColors.mint, strokeWidth: fontSize * 0.11),
          ),
        ),
      ],
    );
  }
}

class _RibbonClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size s) => Path()
    ..lineTo(0, s.height - 20)
    ..lineTo(s.width / 2, s.height)
    ..lineTo(s.width, s.height - 20)
    ..lineTo(s.width, 0)
    ..close();

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class OtioSectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;

  const OtioSectionHeader({super.key, required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, color: OtioColors.magenta, size: 22),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    color: OtioColors.navy,
                    fontSize: 18,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 5),
            Container(width: 34, height: 2.5, color: OtioColors.navy),
          ],
        ),
      ],
    );
  }
}

class OtioOutlinedButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final double? minWidth;
  final double height;

  const OtioOutlinedButton({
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
          foregroundColor: OtioColors.navy,
          side: BorderSide(
            color: onPressed != null ? OtioColors.magenta : OtioColors.border,
            width: 1.2,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
          padding: const EdgeInsets.symmetric(horizontal: 24),
        ),
        child: Text(label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: onPressed != null
                  ? OtioColors.navy
                  : OtioColors.textSecondary,
            )),
      ),
    );
  }
}

class OtioToggleSwitch extends StatelessWidget {
  final bool value;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  const OtioToggleSwitch({
    super.key,
    required this.value,
    this.enabled = true,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled && onChanged != null ? () => onChanged!(!value) : null,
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
            border: Border.all(
                color: enabled ? OtioColors.navy : OtioColors.border,
                width: 1.5),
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
                shape: BoxShape.circle,
                color: !enabled
                    ? OtioColors.disabledThumb
                    : (value ? OtioColors.magenta : OtioColors.navy),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<bool> ensureBluetoothOn(BuildContext context) async {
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
    if (!context.mounted) return false;
    final ok = await showBluetoothOffDialog(context);
    if (!ok) return false;
    try {
      final after = await FlutterBluePlus.adapterState
          .where((s) => s == BluetoothAdapterState.on)
          .first
          .timeout(const Duration(seconds: 4));
      return after == BluetoothAdapterState.on;
    } catch (_) {
      return false;
    }
  } catch (_) {
    return true;
  }
}

Future<bool> showBluetoothOffDialog(BuildContext context) async {
  final res = await showDialog<bool>(
    context: context,
    barrierColor: const Color.fromRGBO(35, 38, 77, 0.45),
    builder: (ctx) => Dialog(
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
                const Text("Bluetooth désactivé",
                    style: TextStyle(
                        color: OtioColors.navy,
                        fontSize: 19,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                const Text(
                  "Votre Bluetooth est désactivé. Allez dans les paramètres de votre téléphone pour l'activer.",
                  style: TextStyle(
                      color: OtioColors.textSecondary,
                      fontSize: 14,
                      height: 1.4),
                ),
                const SizedBox(height: 22),
                Center(
                  child: OtioOutlinedButton(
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
              icon: const Icon(Icons.close_rounded,
                  color: OtioColors.dotInactive, size: 22),
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
          ),
        ],
      ),
    ),
  );
  return res ?? false;
}

class AddObjectPage extends StatelessWidget {
  final PlugConfig initialConfig;

  const AddObjectPage({super.key, required this.initialConfig});

  Future<void> _openPlug(BuildContext context) async {
    if (!await ensureBluetoothOn(context) || !context.mounted) return;
    final res = await Navigator.of(context).push<PlugConfig>(
      MaterialPageRoute(
          builder: (_) => PersonalizePlugPage(initialConfig: initialConfig)),
    );
    if (res != null && context.mounted) Navigator.of(context).pop(res);
  }

  Widget _item(BuildContext context, String label,
      {VoidCallback? onTap, bool ble = false}) {
    return InkWell(
      onTap: onTap ??
          () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(
                    "$label : seule la prise télécommandée est gérée."),
                backgroundColor: OtioColors.navy,
                behavior: SnackBarBehavior.floating,
              )),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(label,
                  style: TextStyle(
                    color: ble ? OtioColors.navy : const Color(0xFF4B5563),
                    fontSize: 15,
                    fontWeight: ble ? FontWeight.w600 : FontWeight.w400,
                  )),
            ),
            if (ble)
              Container(
                margin: const EdgeInsets.only(right: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                    color: OtioColors.mint,
                    borderRadius: BorderRadius.circular(10)),
                child: const Text("BLE",
                    style: TextStyle(
                        color: OtioColors.navy,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700)),
              ),
            const Icon(Icons.chevron_right_rounded,
                color: OtioColors.magenta, size: 24),
          ],
        ),
      ),
    );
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
                  icon: const Icon(Icons.close_rounded,
                      color: OtioColors.navy, size: 28),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(26, 8, 26, 28),
                children: [
                  const OtioSectionHeader(
                      icon: Icons.power_rounded, title: "Prises"),
                  const SizedBox(height: 8),
                  _item(context, "Prise télécommandée",
                      ble: true, onTap: () => _openPlug(context)),
                  const Divider(color: OtioColors.border, height: 26),
                  const OtioSectionHeader(
                      icon: Icons.lightbulb_outline_rounded, title: "Éclairage"),
                  const SizedBox(height: 8),
                  _item(context, "Ampoule connectée"),
                  _item(context, "Bandeau LED"),
                  _item(context, "Interrupteur variateur"),
                  const Divider(color: OtioColors.border, height: 26),
                  const OtioSectionHeader(
                      icon: Icons.wifi_tethering_rounded, title: "Modules"),
                  const SizedBox(height: 8),
                  _item(context, "Module chauffage"),
                  _item(context, "Module éclairage"),
                  _item(context, "Module volets roulants"),
                  const Divider(color: OtioColors.border, height: 26),
                  const OtioSectionHeader(
                      icon: Icons.radio_button_checked_rounded,
                      title: "Passerelle OtioHome"),
                  const SizedBox(height: 8),
                  _item(context, "Passerelle OtioHome"),
                  const Divider(color: OtioColors.border, height: 26),
                  const OtioSectionHeader(
                      icon: Icons.verified_user_outlined, title: "Sécurité"),
                  const SizedBox(height: 8),
                  _item(context, "Caméra"),
                  _item(context, "Capteur de température"),
                  _item(context, "Détecteur de mouvement"),
                  _item(context, "Détecteur d'ouverture"),
                  _item(context, "Thermomètre hygromètre avec écran"),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PersonalizePlugPage extends StatefulWidget {
  final PlugConfig initialConfig;

  const PersonalizePlugPage({super.key, required this.initialConfig});

  @override
  State<PersonalizePlugPage> createState() => _PersonalizePlugPageState();
}

class _PersonalizePlugPageState extends State<PersonalizePlugPage> {
  late TextEditingController _nameCtrl;
  late TextEditingController _macCtrl;
  late String _group;
  late int _colorIdx;
  late int _iconIdx;
  bool _scanning = false;
  List<ScanResult> _results = [];
  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<bool>? _scanningSub;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialConfig.name);
    _macCtrl = TextEditingController(
      text: MacAddressInputFormatter.formatString(widget.initialConfig.mac),
    );
    _group = PlugConfig.groups.contains(widget.initialConfig.group)
        ? widget.initialConfig.group
        : PlugConfig.groups.first;
    _colorIdx = widget.initialConfig.colorIndex
        .clamp(0, OtioColors.swatches.length - 1);
    _iconIdx =
        widget.initialConfig.iconIndex.clamp(0, PlugConfig.icons.length - 1);
    _scanningSub = FlutterBluePlus.isScanning.listen((s) {
      if (mounted) setState(() => _scanning = s);
    });
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _scanningSub?.cancel();
    FlutterBluePlus.stopScan().catchError((_) {});
    _nameCtrl.dispose();
    _macCtrl.dispose();
    super.dispose();
  }

  bool _isOtio(ScanResult r) {
    final name = (r.advertisementData.advName.isNotEmpty
            ? r.advertisementData.advName
            : r.device.platformName)
        .toLowerCase();
    final hasUuid = r.advertisementData.serviceUuids
        .any((g) => g.toString().toLowerCase() == OtioBle.uuidService);
    return hasUuid ||
        name.contains('otio') ||
        name.contains('beewi') ||
        name.contains('plug');
  }

  Future<void> _startScan() async {
    if (!await ensureBluetoothOn(context) || !mounted) return;
    await _scanSub?.cancel();
    setState(() {
      _results = [];
      _scanning = true;
    });
    _scanSub = FlutterBluePlus.scanResults.listen((list) {
      if (!mounted) return;
      final sorted = List<ScanResult>.from(list)
        ..sort((a, b) {
          final ao = _isOtio(a) ? 0 : 1;
          final bo = _isOtio(b) ? 0 : 1;
          return ao != bo ? ao.compareTo(bo) : b.rssi.compareTo(a.rssi);
        });
      setState(() => _results = sorted);
    });
    try {
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 5));
    } catch (e) {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _pickIcon() async {
    final res = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(12))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const OtioSectionHeader(
                icon: Icons.photo_camera_outlined, title: "Icône de l'objet"),
            const SizedBox(height: 16),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 3,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              children: List.generate(PlugConfig.icons.length, (i) {
                return InkWell(
                  onTap: () => Navigator.of(ctx).pop(i),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    decoration: BoxDecoration(
                      color: OtioColors.swatches[_colorIdx],
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: i == _iconIdx
                            ? OtioColors.navy
                            : Colors.transparent,
                        width: 2.2,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(PlugConfig.icons[i],
                            color: OtioColors.navy, size: 30),
                        const SizedBox(height: 4),
                        Text(PlugConfig.iconLabels[i],
                            style: const TextStyle(
                                color: OtioColors.navy,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ],
        ),
      ),
    );
    if (res != null && mounted) setState(() => _iconIdx = res);
  }

  void _submit() {
    final name = _nameCtrl.text.trim().isEmpty
        ? "Prise connectée"
        : _nameCtrl.text.trim();
    final mac = MacAddressInputFormatter.formatString(_macCtrl.text.trim());
    if (mac.isNotEmpty && !OtioBle.macRegex.hasMatch(mac)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Adresse MAC invalide (ex : 5C:XX:XX:XX:XX:XX)."),
        backgroundColor: OtioColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    Navigator.of(context).pop(PlugConfig(
      name: name,
      group: _group,
      colorIndex: _colorIdx,
      iconIndex: _iconIdx,
      mac: mac,
    ));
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
                  icon: const Icon(Icons.close_rounded,
                      color: OtioColors.navy, size: 28),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(26, 8, 26, 20),
                children: [
                  const OtioSectionHeader(
                      icon: Icons.tune_rounded, title: "Personnalisation"),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _nameCtrl,
                    style: const TextStyle(
                        color: OtioColors.navy,
                        fontSize: 15,
                        fontWeight: FontWeight.w500),
                    decoration: const InputDecoration(
                      hintText: "Nom de la prise (ex : Lampe salon)",
                      hintStyle: TextStyle(color: OtioColors.dotInactive),
                      enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: OtioColors.border)),
                      focusedBorder: UnderlineInputBorder(
                          borderSide:
                              BorderSide(color: OtioColors.navy, width: 1.5)),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Center(
                    child: GestureDetector(
                      onTap: _pickIcon,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 90,
                        height: 90,
                        decoration: BoxDecoration(
                          color: OtioColors.swatches[_colorIdx],
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(PlugConfig.icons[_iconIdx],
                            color: OtioColors.navy, size: 46),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: InkWell(
                            onTap: _pickIcon,
                            child: Container(
                              decoration: BoxDecoration(
                                color: OtioColors.swatchBg,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Icon(Icons.photo_camera_rounded,
                                  color: OtioColors.magenta, size: 24),
                            ),
                          ),
                        ),
                      ),
                      ...List.generate(OtioColors.swatches.length, (i) {
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: AspectRatio(
                              aspectRatio: 1,
                              child: InkWell(
                                onTap: () => setState(() => _colorIdx = i),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: OtioColors.swatches[i],
                                    borderRadius: BorderRadius.circular(4),
                                    border: i == _colorIdx
                                        ? Border.all(
                                            color: OtioColors.navy, width: 2.2)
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
                  const SizedBox(height: 28),
                  const OtioSectionHeader(
                      icon: Icons.home_outlined, title: "Groupe"),
                  const SizedBox(height: 12),
                  Container(
                    decoration: const BoxDecoration(
                        border: Border(
                            bottom: BorderSide(color: OtioColors.border))),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _group,
                        isExpanded: true,
                        icon: const Icon(Icons.arrow_drop_down_rounded,
                            color: OtioColors.magenta, size: 28),
                        style: const TextStyle(
                            color: OtioColors.navy,
                            fontSize: 15,
                            fontWeight: FontWeight.w500),
                        items: PlugConfig.groups
                            .map((g) =>
                                DropdownMenuItem(value: g, child: Text(g)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _group = v);
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  const OtioSectionHeader(
                      icon: Icons.bluetooth_rounded,
                      title: "Adresse Bluetooth"),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _macCtrl,
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [MacAddressInputFormatter()],
                    style: const TextStyle(
                        color: OtioColors.navy,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.9),
                    decoration: const InputDecoration(
                      prefixIcon: Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: Text("MAC :",
                            style: TextStyle(
                                color: OtioColors.magenta,
                                fontWeight: FontWeight.w700,
                                fontSize: 14)),
                      ),
                      prefixIconConstraints:
                          BoxConstraints(minWidth: 0, minHeight: 0),
                      hintText: "5C:XX:XX:XX:XX:XX",
                      hintStyle: TextStyle(
                          color: OtioColors.dotInactive,
                          fontWeight: FontWeight.w500),
                      enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: OtioColors.border)),
                      focusedBorder: UnderlineInputBorder(
                          borderSide:
                              BorderSide(color: OtioColors.navy, width: 1.5)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _scanning ? null : _startScan,
                      icon: _scanning
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: OtioColors.magenta))
                          : const Icon(Icons.bluetooth_searching_rounded,
                              color: OtioColors.magenta, size: 19),
                      label: Text(
                        _scanning
                            ? "Recherche en cours (5 s)..."
                            : "Rechercher la prise en Bluetooth",
                        style: const TextStyle(
                            color: OtioColors.navy,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  if (_results.isNotEmpty)
                    Container(
                      decoration: BoxDecoration(
                        color: OtioColors.background,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: OtioColors.border),
                      ),
                      child: Column(
                        children: _results.take(6).map((r) {
                          final label = r.advertisementData.advName.isNotEmpty
                              ? r.advertisementData.advName
                              : r.device.platformName;
                          final mac = MacAddressInputFormatter.formatString(
                              r.device.remoteId.str);
                          final otio = _isOtio(r);
                          return ListTile(
                            dense: true,
                            leading: Icon(
                              otio
                                  ? Icons.power_rounded
                                  : Icons.bluetooth_rounded,
                              color: otio
                                  ? OtioColors.magenta
                                  : OtioColors.textSecondary,
                              size: 20,
                            ),
                            title: Text(
                                label.isNotEmpty ? label : "Appareil BLE",
                                style: const TextStyle(
                                    color: OtioColors.navy,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600)),
                            subtitle: Text(
                                "MAC : $mac${otio ? ' • OTIO détectée' : ''}",
                                style: const TextStyle(fontSize: 11.5)),
                            trailing: const Icon(Icons.chevron_right_rounded,
                                color: OtioColors.magenta),
                            onTap: () {
                              FlutterBluePlus.stopScan().catchError((_) {});
                              setState(() {
                                _macCtrl.text = mac;
                                _scanning = false;
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(26, 8, 26, 20),
              child: OtioOutlinedButton(
                  label: "Suivant",
                  minWidth: double.infinity,
                  height: 46,
                  onPressed: _submit),
            ),
          ],
        ),
      ),
    );
  }
}

class PlugControlPage extends StatefulWidget {
  const PlugControlPage({super.key});

  @override
  State<PlugControlPage> createState() => _PlugControlPageState();
}

class _PlugControlPageState extends State<PlugControlPage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _macCtrl = TextEditingController();
  final FocusNode _macFocus = FocusNode();
  final PageController _heroCtrl = PageController();

  PlugConfig _config = const PlugConfig(
    name: "Prise connectée",
    group: "Ma maison",
    colorIndex: 0,
    iconIndex: 0,
    mac: "",
  );

  BluetoothDevice? device;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  BluetoothCharacteristic? charRelay, charTime, charMode, charSlots;
  bool isConnected = false, isConnecting = false, isPlugOn = false;
  int activeMode = 0, _heroPage = 0;
  String statusMessage = "";
  String? lastSyncText;

  late Timer _clockTimer;
  DateTime _now = DateTime.now();
  TimeOfDay startTime = const TimeOfDay(hour: 17, minute: 0);
  TimeOfDay endTime = const TimeOfDay(hour: 23, minute: 0);
  List<bool> selectedDays = List.filled(7, true);
  static const List<String> _dayLetters = ["L", "M", "M", "J", "V", "S", "D"];

  @override
  void initState() {
    super.initState();
    _loadConfig();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clockTimer.cancel();
    _connSub?.cancel();
    _macCtrl.dispose();
    _macFocus.dispose();
    _heroCtrl.dispose();
    device?.disconnect();
    super.dispose();
  }

  String _two(int n) => n.toString().padLeft(2, '0');
  String _fmt(TimeOfDay t) => "${_two(t.hour)}:${_two(t.minute)}";
  TimeOfDay _round10(TimeOfDay t) {
    final m = ((t.hour * 60 + t.minute) ~/ 10).clamp(0, 143) * 10;
    return TimeOfDay(hour: m ~/ 60, minute: m % 60);
  }

  String _daysSummary() {
    final c = selectedDays.where((d) => d).length;
    if (c == 7) return "Tous les jours";
    if (c == 0) return "Aucun jour";
    const names = ["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"];
    return [for (int i = 0; i < 7; i++) if (selectedDays[i]) names[i]].join(" ");
  }

  Future<void> _loadConfig() async {
    final p = await SharedPreferences.getInstance();
    final mac =
        MacAddressInputFormatter.formatString(p.getString("otio_saved_mac") ?? "");
    if (!mounted) return;
    setState(() {
      _config = PlugConfig(
        name: p.getString("otio_device_name") ?? "Prise connectée",
        group: p.getString("otio_device_group") ?? "Ma maison",
        colorIndex: (p.getInt("otio_tile_color_index") ?? 0)
            .clamp(0, OtioColors.swatches.length - 1),
        iconIndex: (p.getInt("otio_icon_index") ?? 0)
            .clamp(0, PlugConfig.icons.length - 1),
        mac: mac,
      );
      _macCtrl.text = mac;
    });
  }

  Future<void> _saveConfig(PlugConfig c) async {
    final p = await SharedPreferences.getInstance();
    await p.setString("otio_saved_mac", c.mac);
    await p.setString("otio_device_name", c.name);
    await p.setString("otio_device_group", c.group);
    await p.setInt("otio_tile_color_index", c.colorIndex);
    await p.setInt("otio_icon_index", c.iconIndex);
  }

  Future<void> _applyConfig(PlugConfig? u) async {
    if (u == null) return;
    await _saveConfig(u);
    if (!mounted) return;
    setState(() {
      _config = u;
      _macCtrl.text = u.mac;
    });
    if (!isConnected && OtioBle.macRegex.hasMatch(u.mac)) await connectPlug();
  }

  Future<void> _openAddObject() async {
    final u = await Navigator.of(context).push<PlugConfig>(
      MaterialPageRoute(builder: (_) => AddObjectPage(initialConfig: _config)),
    );
    await _applyConfig(u);
  }

  Future<void> _openPersonalize() async {
    final u = await Navigator.of(context).push<PlugConfig>(
      MaterialPageRoute(
          builder: (_) => PersonalizePlugPage(initialConfig: _config)),
    );
    await _applyConfig(u);
  }

  Future<void> connectPlug() async {
    final mac = MacAddressInputFormatter.formatString(_macCtrl.text.trim());
    _macCtrl.text = mac;
    if (!OtioBle.macRegex.hasMatch(mac)) {
      _snack("Adresse MAC incomplète (ex : 5C:XX:XX:XX:XX:XX).", error: true);
      _macFocus.requestFocus();
      return;
    }
    if (!await ensureBluetoothOn(context) || !mounted) return;
    _config = _config.copyWith(mac: mac);
    await _saveConfig(_config);
    if (mounted) FocusScope.of(context).unfocus();

    setState(() {
      isConnecting = true;
      statusMessage = "Connexion à $mac...";
    });

    try {
      await _connSub?.cancel();
      charRelay = charTime = charMode = charSlots = null;
      device = BluetoothDevice.fromId(mac);
      await device!.connect(autoConnect: false);
      try {
        await device!.requestMtu(128);
      } catch (_) {}

      _connSub = device!.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected &&
            isConnected &&
            mounted) {
          setState(() {
            isConnected = isConnecting = false;
            charRelay = charTime = charMode = charSlots = null;
            statusMessage = "Connexion Bluetooth perdue.";
          });
        }
      });

      final services = await device!.discoverServices();
      for (final s in services) {
        for (final c in s.characteristics) {
          final id = c.uuid.toString().toLowerCase();
          if (id == OtioBle.uuidRelay) charRelay = c;
          if (id == OtioBle.uuidLocalTime) charTime = c;
          if (id == OtioBle.uuidProfileMode) charMode = c;
          if (id == OtioBle.uuidTimeSlots) charSlots = c;
        }
      }

      if (charRelay == null) {
        await _connSub?.cancel();
        await device?.disconnect();
        if (!mounted) return;
        setState(() {
          isConnecting = isConnected = false;
          statusMessage = "Prise OTIO non reconnue sur cette adresse MAC.";
        });
        return;
      }

      try {
        final v = await charRelay!.read();
        if (v.isNotEmpty) isPlugOn = v[0] == 1;
      } catch (_) {}
      if (charMode != null) {
        try {
          final v = await charMode!.read();
          if (v.isNotEmpty) activeMode = v[0];
        } catch (_) {}
      }
      if (charSlots != null) {
        try {
          final v = await charSlots!.read();
          if (v.length >= 6 && v[1] >= 1 && v[2] <= 143 && v[4] <= 143) {
            startTime = TimeOfDay(hour: (v[2] * 10) ~/ 60, minute: (v[2] * 10) % 60);
            endTime = TimeOfDay(hour: (v[4] * 10) ~/ 60, minute: (v[4] * 10) % 60);
            final mask = v[3] & 0x7F;
            selectedDays = List.generate(7, (i) => (mask & (1 << i)) != 0);
          }
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        isConnected = true;
        isConnecting = false;
        statusMessage = "";
      });
      _snack("Connecté à MAC : $mac");
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isConnected = isConnecting = false;
        statusMessage = "Impossible de se connecter : $e";
      });
    }
  }

  Future<void> disconnectPlug() async {
    await _connSub?.cancel();
    await device?.disconnect();
    if (!mounted) return;
    setState(() {
      isConnected = isConnecting = false;
      charRelay = charTime = charMode = charSlots = null;
      statusMessage = "";
    });
  }

  Future<void> togglePlug(bool value) async {
    if (charRelay == null) return;
    try {
      await charRelay!.write([value ? 1 : 0]);
      if (mounted) setState(() => isPlugOn = value);
    } catch (e) {
      _snack("Erreur ON/OFF : $e", error: true);
    }
  }

  Future<void> syncClock() async {
    if (charTime == null) return;
    try {
      final n = DateTime.now();
      final str = "${_two(n.year % 100)}${_two(n.month)}${_two(n.day)}"
          "${_two(n.hour)}${_two(n.minute)}${_two(n.second)}";
      await charTime!.write(ascii.encode(str));
      if (!mounted) return;
      setState(() => lastSyncText = "Synchronisée à ${_two(n.hour)}:${_two(n.minute)}");
      _snack("Horloge synchronisée (${_two(n.hour)}:${_two(n.minute)})");
    } catch (e) {
      _snack("Erreur horloge : $e", error: true);
    }
  }

  Future<void> sendSchedule() async {
    if (charSlots == null) return;
    try {
      int mask = 0;
      for (int i = 0; i < 7; i++) {
        if (selectedDays[i]) mask |= (1 << i);
      }
      if (mask == 0) {
        _snack("Sélectionnez au moins un jour.", error: true);
        return;
      }
      final sByte = ((startTime.hour * 60 + startTime.minute) ~/ 10).clamp(0, 143);
      final eByte = ((endTime.hour * 60 + endTime.minute) ~/ 10).clamp(0, 143);
      final flags = mask | 0x80;
      final buf = List.filled(58, 0)
        ..[0] = 2
        ..[1] = 1
        ..[2] = sByte
        ..[3] = flags
        ..[4] = eByte
        ..[5] = flags;
      await charSlots!.write(buf, allowLongWrite: true);
      if (charMode != null) await charMode!.write([2]);
      if (mounted) setState(() => activeMode = 2);
      _snack("Programmation enregistrée et activée !");
    } catch (e) {
      _snack("Erreur calendrier : $e", error: true);
    }
  }

  Future<void> disableSchedule() async {
    if (charMode == null) return;
    try {
      await charMode!.write([0]);
      if (mounted) setState(() => activeMode = 0);
      _snack("Programmation désactivée (mode manuel).");
    } catch (e) {
      _snack("Erreur : $e", error: true);
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? OtioColors.danger : OtioColors.navy,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ));
  }

  Future<void> _pickTime(bool isStart) async {
    final t = await showTimePicker(
      context: context,
      initialTime: isStart ? startTime : endTime,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (t != null && mounted) {
      setState(() => isStart ? startTime = t : endTime = t);
    }
  }

  Widget _hero(Color bg, String title, String sub, {Widget? logo}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(35, 38, 77, 0.12),
              blurRadius: 10,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Stack(
          children: [
            if (logo != null) Positioned(right: 18, top: 22, child: logo),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          height: 1.15)),
                  const SizedBox(height: 6),
                  Text(sub,
                      style: const TextStyle(
                          color: Color(0xFFE9EEF5),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500)),
                  const SizedBox(height: 10),
                  Container(
                    width: 42,
                    height: 3.5,
                    decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(2)),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: IconButton(
                onPressed: _openPersonalize,
                icon: const Icon(Icons.settings_rounded,
                    color: Colors.white, size: 24),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(Color tile, IconData icon, Color iconColor, String title,
      String sub, Widget trailing,
      {VoidCallback? onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                  color: tile, borderRadius: BorderRadius.circular(7)),
              child: Icon(icon, color: iconColor, size: 28),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: isConnected
                              ? OtioColors.navy
                              : OtioColors.textSecondary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(sub,
                      style: const TextStyle(
                          color: OtioColors.textSecondary, fontSize: 12.5)),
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

  Widget _timeBox(String label, TimeOfDay time, VoidCallback onTap) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: const BoxDecoration(
            border: Border(
                bottom: BorderSide(color: OtioColors.border, width: 1.3)),
          ),
          child: Column(
            children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 11.5, color: OtioColors.textSecondary)),
              const SizedBox(height: 2),
              Text(_fmt(time),
                  style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: OtioColors.navy)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _magentaBtn(String label, IconData icon, VoidCallback? onPressed,
      {bool spin = false}) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: OtioColors.magenta,
          foregroundColor: Colors.white,
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 20),
        ),
        onPressed: onPressed,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
            spin
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : Icon(icon, size: 24),
          ],
        ),
      ),
    );
  }

  Widget _drawer() {
    return Drawer(
      backgroundColor: Colors.white,
      child: Column(
        children: [
          SizedBox(
            height: 185,
            width: double.infinity,
            child: Stack(
              children: [
                Align(
                  alignment: Alignment.topCenter,
                  child: ClipPath(
                    clipper: _RibbonClipper(),
                    child: Container(
                      width: 122,
                      height: 148,
                      color: OtioColors.navy,
                      padding: const EdgeInsets.only(bottom: 18),
                      alignment: Alignment.bottomCenter,
                      child: const OtioBrandLogo(onDark: true, fontSize: 23),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 6,
                  child: Column(
                    children: [
                      Text(isConnected ? "Prise connectée" : "Prise hors ligne",
                          style: TextStyle(
                              color: isConnected
                                  ? OtioColors.magenta
                                  : OtioColors.textSecondary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600)),
                      if (_config.mac.isNotEmpty)
                        Text("MAC : ${_config.mac}",
                            style: const TextStyle(
                                color: OtioColors.navy,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(color: OtioColors.border, height: 1),
          ListTile(
            leading: const Icon(Icons.add_circle_outline_rounded,
                color: OtioColors.magenta),
            title: const Text("Ajouter un objet",
                style: TextStyle(color: OtioColors.navy)),
            trailing: const Icon(Icons.chevron_right_rounded,
                color: OtioColors.magenta),
            onTap: () {
              Navigator.of(context).pop();
              _openAddObject();
            },
          ),
          ListTile(
            leading: const Icon(Icons.tune_rounded, color: OtioColors.navy),
            title: const Text("Personnaliser la prise",
                style: TextStyle(color: OtioColors.navy)),
            onTap: () {
              Navigator.of(context).pop();
              _openPersonalize();
            },
          ),
          ListTile(
            leading: const Icon(Icons.sync_rounded, color: OtioColors.navy),
            title: const Text("Synchroniser l'horloge"),
            enabled: isConnected,
            onTap: () {
              Navigator.of(context).pop();
              syncClock();
            },
          ),
          ListTile(
            leading: const Icon(Icons.pause_circle_outline_rounded,
                color: OtioColors.navy),
            title: const Text("Repasser en mode manuel"),
            enabled: isConnected,
            onTap: () {
              Navigator.of(context).pop();
              disableSchedule();
            },
          ),
          const Divider(color: OtioColors.border, height: 1),
          ListTile(
            leading: Icon(
              isConnected ? Icons.link_off_rounded : Icons.bluetooth_rounded,
              color: isConnected ? OtioColors.danger : OtioColors.magenta,
            ),
            title: Text(
                isConnected ? "Déconnecter la prise" : "Connecter la prise"),
            onTap: () {
              Navigator.of(context).pop();
              isConnected ? disconnectPlug() : connectPlug();
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasMac = OtioBle.macRegex.hasMatch(_macCtrl.text.trim());
    final plugColor = OtioColors.swatches[_config.colorIndex];
    final rStart = _round10(startTime);
    final rEnd = _round10(endTime);
    final rounded = startTime.minute % 10 != 0 || endTime.minute % 10 != 0;

    return Scaffold(
      key: _scaffoldKey,
      drawer: _drawer(),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 16, 2),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.menu_rounded,
                        color: OtioColors.navy, size: 28),
                    onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                  ),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: OtioColors.border),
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
                                ? OtioColors.magenta
                                : (isConnecting
                                    ? OtioColors.amber
                                    : OtioColors.dotInactive),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isConnected
                              ? "Connectée"
                              : (isConnecting ? "Connexion..." : "Hors ligne"),
                          style: const TextStyle(
                              color: OtioColors.navy,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600),
                        ),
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
                children: List.generate(
                  2,
                  (i) => Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _heroPage == i
                          ? OtioColors.magenta
                          : OtioColors.dotInactive,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  SizedBox(
                    height: 158,
                    child: PageView(
                      controller: _heroCtrl,
                      onPageChanged: (i) => setState(() => _heroPage = i),
                      children: [
                        _hero(
                          OtioColors.navy,
                          _config.group,
                          isConnected
                              ? "${_config.name} • ${isPlugOn ? 'Allumée' : 'Éteinte'}"
                              : _config.name,
                          logo: const OtioBrandLogo(onDark: true, fontSize: 22),
                        ),
                        _hero(
                          OtioColors.olive,
                          "Programmation\nhoraire",
                          activeMode == 2
                              ? "Active • ${_fmt(rStart)} → ${_fmt(rEnd)}"
                              : "En veille (mode manuel)",
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (!hasMac && !isConnected)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _magentaBtn(
                          "Ajouter un objet", Icons.add_rounded, _openAddObject),
                    ),
                  if (hasMac || isConnected) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: OtioColors.border),
                            ),
                            child: TextField(
                              controller: _macCtrl,
                              focusNode: _macFocus,
                              enabled: !isConnected && !isConnecting,
                              autocorrect: false,
                              enableSuggestions: false,
                              textCapitalization: TextCapitalization.characters,
                              inputFormatters: [MacAddressInputFormatter()],
                              style: const TextStyle(
                                  color: OtioColors.navy,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.9),
                              decoration: const InputDecoration(
                                border: InputBorder.none,
                                contentPadding:
                                    EdgeInsets.symmetric(vertical: 12),
                                prefixIcon: Align(
                                  widthFactor: 1.0,
                                  alignment: Alignment.center,
                                  child: Padding(
                                    padding: EdgeInsets.only(right: 6),
                                    child: Text("MAC :",
                                        style: TextStyle(
                                            color: OtioColors.magenta,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14)),
                                  ),
                                ),
                                prefixIconConstraints:
                                    BoxConstraints(minWidth: 0, minHeight: 0),
                                hintText: "5C:XX:XX:XX:XX:XX",
                                hintStyle: TextStyle(
                                    color: OtioColors.dotInactive,
                                    fontWeight: FontWeight.w500),
                              ),
                            ),
                          ),
                          if (statusMessage.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(left: 4, top: 6),
                              child: Text(statusMessage,
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: isConnecting
                                          ? OtioColors.textSecondary
                                          : OtioColors.danger)),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      children: [
                        _row(
                          isConnected && isPlugOn
                              ? plugColor
                              : OtioColors.tileMuted,
                          PlugConfig.icons[_config.iconIndex],
                          isConnected && isPlugOn
                              ? OtioColors.navy
                              : OtioColors.textSecondary,
                          _config.name,
                          !isConnected
                              ? "Déconnectée"
                              : "${isPlugOn ? 'Allumée' : 'Éteinte'} • ${activeMode == 2 ? 'Mode horaire' : 'Mode manuel'}",
                          OtioToggleSwitch(
                              value: isPlugOn,
                              enabled: isConnected,
                              onChanged: togglePlug),
                          onTap: isConnected
                              ? () => togglePlug(!isPlugOn)
                              : _openPersonalize,
                        ),
                        _row(
                          OtioColors.amber,
                          Icons.schedule_rounded,
                          OtioColors.navy,
                          "Horloge interne",
                          "${_two(_now.hour)}:${_two(_now.minute)}:${_two(_now.second)} • ${lastSyncText ?? '${_two(_now.day)}/${_two(_now.month)}/${_now.year}'}",
                          OutlinedButton(
                            onPressed: isConnected ? syncClock : null,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: OtioColors.navy,
                              side: BorderSide(
                                  color: isConnected
                                      ? OtioColors.magenta
                                      : OtioColors.border,
                                  width: 1.2),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 6),
                              minimumSize: const Size(0, 32),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(3)),
                            ),
                            child: const Text("Sync",
                                style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600)),
                          ),
                        ),
                        _row(
                          activeMode == 2 ? plugColor : OtioColors.tileMuted,
                          Icons.calendar_today_outlined,
                          activeMode == 2
                              ? OtioColors.navy
                              : OtioColors.textSecondary,
                          "Calendrier",
                          activeMode == 2
                              ? "${_fmt(rStart)} → ${_fmt(rEnd)} • ${_daysSummary()}"
                              : "Désactivé (mode manuel)",
                          OtioToggleSwitch(
                            value: activeMode == 2,
                            enabled: isConnected,
                            onChanged: (v) =>
                                v ? sendSchedule() : disableSchedule(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: OtioColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const OtioSectionHeader(
                              icon: Icons.calendar_month_rounded,
                              title: "Plage horaire"),
                          const SizedBox(height: 6),
                          const Text("Pas de 10 minutes stocké dans la prise.",
                              style: TextStyle(
                                  fontSize: 12,
                                  color: OtioColors.textSecondary)),
                          const SizedBox(height: 14),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: List.generate(7, (i) {
                              final a = selectedDays[i];
                              return GestureDetector(
                                onTap: () => setState(
                                    () => selectedDays[i] = !selectedDays[i]),
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: a ? OtioColors.navy : Colors.white,
                                    border: Border.all(
                                        color: a
                                            ? OtioColors.navy
                                            : OtioColors.border),
                                  ),
                                  child: Text(_dayLetters[i],
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: a
                                              ? Colors.white
                                              : OtioColors.textSecondary)),
                                ),
                              );
                            }),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              _timeBox("Allumage", startTime,
                                  () => _pickTime(true)),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 12),
                                child: Icon(Icons.arrow_forward_rounded,
                                    color: OtioColors.magenta, size: 20),
                              ),
                              _timeBox("Extinction", endTime,
                                  () => _pickTime(false)),
                            ],
                          ),
                          if (rounded) ...[
                            const SizedBox(height: 8),
                            Text(
                                "Arrondi envoyé : ${_fmt(rStart)} → ${_fmt(rEnd)}",
                                style: const TextStyle(
                                    fontSize: 11.5, color: OtioColors.warning)),
                          ],
                          const SizedBox(height: 16),
                          OtioOutlinedButton(
                            label: "Enregistrer la programmation",
                            minWidth: double.infinity,
                            height: 42,
                            onPressed: isConnected ? sendSchedule : null,
                          ),
                          if (isConnected)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: disconnectPlug,
                                icon: const Icon(Icons.link_off_rounded,
                                    size: 16, color: OtioColors.textSecondary),
                                label: const Text("Déconnecter la prise",
                                    style: TextStyle(
                                        color: OtioColors.textSecondary,
                                        fontSize: 12.5)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (hasMac || isConnected)
              Container(
                color: OtioColors.background,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: _magentaBtn(
                  isConnecting
                      ? "Connexion en cours..."
                      : (isConnected
                          ? "Ajouter un objet"
                          : "Connecter la prise"),
                  isConnected ? Icons.add_rounded : Icons.bluetooth_rounded,
                  isConnecting
                      ? null
                      : (isConnected ? _openAddObject : connectPlug),
                  spin: isConnecting,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
// FIN DU FICHIER lib/main.dart