import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/models.dart';
import '../services/fleet_controller.dart';
import '../services/host_connection.dart';
import '../theme/aether_theme.dart';
import '../widgets/liquid_glass_surface.dart';
import '../widgets/specular_pill_button.dart';

enum PairEntryMode { qr, manual }

/// QR scanner & manual JSON/URL pairing flow for adding a Linux laptop bridge.
class PairHostScreen extends StatefulWidget {
  const PairHostScreen({
    required this.fleet,
    this.initialMode = PairEntryMode.qr,
    super.key,
  });

  final FleetController fleet;
  final PairEntryMode initialMode;

  @override
  State<PairHostScreen> createState() => _PairHostScreenState();
}

class _PairHostScreenState extends State<PairHostScreen> {
  late PairEntryMode _mode;
  MobileScannerController? _scannerController;
  bool _torchOn = false;
  bool _busy = false;
  String? _error;

  final _jsonController = TextEditingController();
  final _lanUrlController = TextEditingController(
    text: 'http://192.168.1.10:7777',
  );
  final _tailscaleUrlController = TextEditingController();
  final _hostnameController = TextEditingController();
  final _tokenController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    if (_mode == PairEntryMode.qr) {
      _initScanner();
    }
  }

  void _initScanner() {
    _scannerController ??= MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
    );
  }

  @override
  void dispose() {
    _scannerController?.dispose();
    _jsonController.dispose();
    _lanUrlController.dispose();
    _tailscaleUrlController.dispose();
    _hostnameController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _handleRawQr(String raw) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final host = PairedHost.fromQrPayload(raw);
      await widget.fleet.addOrUpdateHost(host);
      if (mounted) {
        Navigator.of(context).pop(host);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Invalid Aether QR payload: $e';
        });
      }
    }
  }

  Future<void> _handleManualSubmit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final rawJson = _jsonController.text.trim();
      if (rawJson.isNotEmpty) {
        final host = PairedHost.fromQrPayload(rawJson);
        await widget.fleet.addOrUpdateHost(host);
        if (mounted) Navigator.of(context).pop(host);
        return;
      }

      final lan = _lanUrlController.text.trim();
      final token = _tokenController.text.trim();
      if (lan.isEmpty || token.isEmpty) {
        throw Exception('Enter either QR JSON or both Host URL and Token.');
      }

      final host = await HostConnection.probeAndValidate(
        lanUrl: lan,
        tailscaleUrl: _tailscaleUrlController.text.trim(),
        token: token,
        fallbackHostname: _hostnameController.text.trim().isEmpty
            ? null
            : _hostnameController.text.trim(),
      );
      await widget.fleet.addOrUpdateHost(host);
      if (mounted) Navigator.of(context).pop(host);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aether;

    return Scaffold(
      backgroundColor: p.canvasBase,
      body: AetherCanvasBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    LiquidGlassPill(
                      onTap: () => Navigator.of(context).pop(),
                      padding: const EdgeInsets.all(10),
                      child: Icon(
                        LucideIcons.arrowLeft,
                        size: 18,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Pair Laptop',
                        style: AetherTypography.screenTitle(p, size: 22),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: LiquidGlassPill(
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      _ModeSegment(
                        label: 'Scan QR',
                        icon: LucideIcons.qrCode,
                        selected: _mode == PairEntryMode.qr,
                        onTap: () {
                          setState(() {
                            _mode = PairEntryMode.qr;
                            _error = null;
                            _initScanner();
                          });
                        },
                      ),
                      _ModeSegment(
                        label: 'Manual Entry',
                        icon: LucideIcons.keyRound,
                        selected: _mode == PairEntryMode.manual,
                        onTap: () {
                          setState(() {
                            _mode = PairEntryMode.manual;
                            _error = null;
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: LiquidGlassSurface(
                    borderRadius: 16,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          LucideIcons.circleAlert,
                          size: 16,
                          color: p.statusError,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: AetherTypography.metadata(
                              p,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: _mode == PairEntryMode.qr
                    ? _buildQrScanner(p)
                    : _buildManualForm(p),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQrScanner(AetherPalette p) {
    _initScanner();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      child: Column(
        children: [
          Expanded(
            child: LiquidGlassSurface(
              borderRadius: 26,
              padding: const EdgeInsets.all(10),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(
                      controller: _scannerController,
                      onDetect: (capture) {
                        for (final barcode in capture.barcodes) {
                          final trimmed = barcode.rawValue?.trim();
                          if (trimmed != null &&
                              (trimmed.startsWith('{') ||
                                  trimmed.startsWith('aether://'))) {
                            _handleRawQr(trimmed);
                            break;
                          }
                        }
                      },
                      errorBuilder: (context, error) {
                        return Container(
                          color: p.codeContainer,
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                LucideIcons.cameraOff,
                                size: 32,
                                color: p.textMuted,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Camera preview unavailable',
                                style: AetherTypography.cardHeading(p),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Switch to Manual Entry to paste the pairing JSON or URL.',
                                style: AetherTypography.metadata(p),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    Center(
                      child: Container(
                        width: 220,
                        height: 220,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.72),
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: QuietGlassPill(
                        onTap: () {
                          _scannerController?.toggleTorch();
                          setState(() => _torchOn = !_torchOn);
                        },
                        padding: const EdgeInsets.all(10),
                        child: Icon(
                          _torchOn
                              ? LucideIcons.flashlight
                              : LucideIcons.flashlightOff,
                          size: 18,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Run aether-bridge pair on your Linux laptop and point the camera at the terminal QR code.',
            textAlign: TextAlign.center,
            style: AetherTypography.metadata(p, size: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildManualForm(AetherPalette p) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        LiquidGlassSurface(
          borderRadius: 24,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Paste QR JSON', style: AetherTypography.cardHeading(p)),
              const SizedBox(height: 6),
              Text(
                'Paste the JSON payload printed by aether-bridge to pair without a camera.',
                style: AetherTypography.metadata(p),
              ),
              const SizedBox(height: 12),
              _GlassInputField(
                controller: _jsonController,
                hintText:
                    '{"v":1,"machineId":"...","hostname":"...","lanUrl":"http://192.168.1.10:7777","token":"..."}',
                maxLines: 4,
                monospace: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        LiquidGlassSurface(
          borderRadius: 24,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Or enter endpoint manually',
                style: AetherTypography.cardHeading(p),
              ),
              const SizedBox(height: 14),
              Text('LAN URL', style: AetherTypography.metadata(p)),
              const SizedBox(height: 6),
              _GlassInputField(
                controller: _lanUrlController,
                hintText: 'http://192.168.1.10:7777',
                monospace: true,
              ),
              const SizedBox(height: 12),
              Text(
                'Tailscale URL (optional)',
                style: AetherTypography.metadata(p),
              ),
              const SizedBox(height: 6),
              _GlassInputField(
                controller: _tailscaleUrlController,
                hintText: 'http://100.64.0.10:7777',
                monospace: true,
              ),
              const SizedBox(height: 12),
              Text(
                'Hostname (optional)',
                style: AetherTypography.metadata(p),
              ),
              const SizedBox(height: 6),
              _GlassInputField(
                controller: _hostnameController,
                hintText: 'my-linux-laptop',
              ),
              const SizedBox(height: 12),
              Text('Bridge Token', style: AetherTypography.metadata(p)),
              const SizedBox(height: 6),
              _GlassInputField(
                controller: _tokenController,
                hintText: '64-hex-char-secret',
                monospace: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SpecularPillButton(
          label: 'Verify & Pair Laptop',
          icon: LucideIcons.link,
          expanded: true,
          loading: _busy,
          onPressed: _busy ? null : _handleManualSubmit,
        ),
      ],
    );
  }
}

class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final bg = selected
        ? (p.isDark ? const Color(0x1DFFFFFF) : const Color(0x140F172A))
        : Colors.transparent;
    final fg = selected ? p.textPrimary : p.textMuted;

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9999),
            color: bg,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 7),
              Text(
                label,
                style: AetherTypography.buttonLabel(p, size: 13.5, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlassInputField extends StatelessWidget {
  const _GlassInputField({
    required this.controller,
    required this.hintText,
    this.maxLines = 1,
    this.monospace = false,
  });

  final TextEditingController controller;
  final String hintText;
  final int maxLines;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return Container(
      decoration: BoxDecoration(
        color: p.codeContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        style: monospace
            ? AetherTypography.code(p)
            : AetherTypography.bodyProse(p),
        decoration: InputDecoration.collapsed(
          hintText: hintText,
          hintStyle: (monospace
                  ? AetherTypography.code(p)
                  : AetherTypography.bodyProse(p))
              .copyWith(color: p.textSubtle),
        ),
      ),
    );
  }
}
