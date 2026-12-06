// KloubiX Smartphone OS
// Copyright (C) 2026  Marcel Joachim Kloubert
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.

// Demo and test app for the Fairphone 5. Four pages:
// - Animation: frames per second, to see if the GPU renders smoothly.
// - Touch: draw with one or more fingers.
// - Input: a text field, to test the on-screen keyboard.
// - Info: screen size, kernel, and which GPU device files the app has open.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

void main() => runApp(const DemoApp());

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FP5 Demo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.teal,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _index = 0;

  static const _titles = ['Animation', 'Touch', 'Input', 'Info'];

  Widget _page() {
    switch (_index) {
      case 1:
        return const TouchPage();
      case 2:
        return const InputPage();
      case 3:
        return const InfoPage();
      default:
        return const AnimationPage();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('FP5 Demo: ${_titles[_index]}')),
      body: _page(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.animation), label: 'Animation'),
          NavigationDestination(icon: Icon(Icons.touch_app), label: 'Touch'),
          NavigationDestination(icon: Icon(Icons.keyboard), label: 'Input'),
          NavigationDestination(icon: Icon(Icons.info_outline), label: 'Info'),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- Animation

class AnimationPage extends StatefulWidget {
  const AnimationPage({super.key});

  @override
  State<AnimationPage> createState() => _AnimationPageState();
}

class _AnimationPageState extends State<AnimationPage>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  int _frames = 0;
  double _fps = 0;
  double _t = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration elapsed) {
    _frames++;
    final dt = elapsed - _last;
    if (dt >= const Duration(seconds: 1)) {
      _fps = _frames * 1000000 / dt.inMicroseconds;
      _frames = 0;
      _last = elapsed;
    }
    setState(() => _t = elapsed.inMicroseconds / 1000000);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        const SizedBox(height: 16),
        Text('${_fps.toStringAsFixed(1)} frames per second',
            style: text.headlineMedium),
        const SizedBox(height: 8),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'Smooth is about 60 or more. Low values mean slow rendering.',
            textAlign: TextAlign.center,
          ),
        ),
        Expanded(
          child: CustomPaint(painter: _SpinPainter(_t), size: Size.infinite),
        ),
      ],
    );
  }
}

class _SpinPainter extends CustomPainter {
  _SpinPainter(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * 0.35;
    for (var i = 0; i < 12; i++) {
      final a = t * 1.5 + i * math.pi / 6;
      final p = center + Offset(math.cos(a), math.sin(a)) * radius;
      final paint = Paint()
        ..color =
            HSVColor.fromAHSV(1, (i * 30 + t * 60) % 360, 0.7, 0.9).toColor();
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(a * 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: 44, height: 44),
          const Radius.circular(10),
        ),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_SpinPainter oldDelegate) => oldDelegate.t != t;
}

// -------------------------------------------------------------------- Touch

class TouchPage extends StatefulWidget {
  const TouchPage({super.key});

  @override
  State<TouchPage> createState() => _TouchPageState();
}

class _TouchPageState extends State<TouchPage> {
  final List<List<Offset>> _lines = [];
  final Map<int, List<Offset>> _active = {};
  int _maxFingers = 0;

  void _down(PointerDownEvent e) {
    setState(() {
      final line = [e.localPosition];
      _active[e.pointer] = line;
      _lines.add(line);
      _maxFingers = math.max(_maxFingers, _active.length);
    });
  }

  void _move(PointerMoveEvent e) {
    final line = _active[e.pointer];
    if (line == null) return;
    setState(() => line.add(e.localPosition));
  }

  void _up(PointerEvent e) {
    setState(() => _active.remove(e.pointer));
  }

  void _clear() {
    setState(() {
      _lines.clear();
      _maxFingers = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text('Fingers now: ${_active.length}   '
                    'Most at once: $_maxFingers   Lines: ${_lines.length}'),
              ),
              TextButton(onPressed: _clear, child: const Text('Clear')),
            ],
          ),
        ),
        Expanded(
          child: ClipRect(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              child: CustomPaint(
                painter: _LinePainter(_lines),
                size: Size.infinite,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.lines);

  final List<List<Offset>> lines;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final paint = Paint()
        ..color = HSVColor.fromAHSV(1, (i * 47) % 360, 0.8, 0.9).toColor()
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      if (line.length == 1) {
        canvas.drawCircle(line.first, 4, paint..style = PaintingStyle.fill);
        continue;
      }
      final path = Path()..moveTo(line.first.dx, line.first.dy);
      for (final p in line.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  // The lists change in place, so always paint again.
  @override
  bool shouldRepaint(_LinePainter oldDelegate) => true;
}

// -------------------------------------------------------------------- Input

class InputPage extends StatefulWidget {
  const InputPage({super.key});

  @override
  State<InputPage> createState() => _InputPageState();
}

class _InputPageState extends State<InputPage> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Tap the field. The on-screen keyboard should open.'),
        const SizedBox(height: 12),
        TextField(
          controller: _controller,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            labelText: 'Type here',
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        Text('Characters: ${_controller.text.characters.length}'),
        const SizedBox(height: 4),
        Text('Text: ${_controller.text}'),
      ],
    );
  }
}

// --------------------------------------------------------------------- Info

class InfoPage extends StatefulWidget {
  const InfoPage({super.key});

  @override
  State<InfoPage> createState() => _InfoPageState();
}

class _InfoPageState extends State<InfoPage> {
  // GPU device files (/dev/dri/...) this app has open. A render node
  // (renderD128) means the app talks to the GPU driver.
  static List<String> _openGpuFiles() {
    final found = <String>{};
    try {
      for (final e in Directory('/proc/self/fd').listSync(followLinks: false)) {
        try {
          final target = Link(e.path).targetSync();
          if (target.startsWith('/dev/dri/')) found.add(target);
        } catch (_) {
          // The file was closed while we looked. Ignore it.
        }
      }
    } catch (_) {
      // No /proc (not Linux). Show nothing.
    }
    return found.toList()..sort();
  }

  static String _env(String name) => Platform.environment[name] ?? '(not set)';

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final view = View.of(context);
    final gpu = _openGpuFiles();
    final hasRender = gpu.any((f) => f.contains('renderD'));
    final rows = <MapEntry<String, String>>[
      MapEntry(
        'GPU',
        hasRender
            ? 'Render node open: probably GPU rendering'
            : 'No render node open: maybe software rendering',
      ),
      MapEntry('GPU files', gpu.isEmpty ? '(none)' : gpu.join(', ')),
      MapEntry('Screen (logical)',
          '${mq.size.width.toStringAsFixed(0)} x ${mq.size.height.toStringAsFixed(0)}'),
      MapEntry('Screen (pixels)',
          '${view.physicalSize.width.toStringAsFixed(0)} x ${view.physicalSize.height.toStringAsFixed(0)}'),
      MapEntry('Pixel ratio', mq.devicePixelRatio.toStringAsFixed(2)),
      MapEntry('Kernel', Platform.operatingSystemVersion),
      MapEntry('CPUs', '${Platform.numberOfProcessors}'),
      MapEntry('Locale', Platform.localeName),
      MapEntry('WAYLAND_DISPLAY', _env('WAYLAND_DISPLAY')),
      MapEntry('XDG_SESSION_TYPE', _env('XDG_SESSION_TYPE')),
      MapEntry('GDK_BACKEND', _env('GDK_BACKEND')),
    ];
    return RefreshIndicator(
      onRefresh: () async => setState(() {}),
      child: ListView(
        children: [
          for (final r in rows)
            ListTile(title: Text(r.key), subtitle: SelectableText(r.value)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton.icon(
              onPressed: () => setState(() {}),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh'),
            ),
          ),
        ],
      ),
    );
  }
}
