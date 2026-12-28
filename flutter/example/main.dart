import 'package:flutter/widgets.dart';
import 'package:monoid/monoid.dart';

void main() {
  // Put the key of an app of yours here.
  Monoid.start('mnd_app_00000000000000000000000000000000', version: '1.0.0', build: '1', debug: true);
  runApp(const ExampleApp());
}

/// Two pages, which the observer reports as `/` and `/order/*`.
class ExampleApp extends StatelessWidget {
  /// The app.
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => WidgetsApp(
        color: const Color(0xFFFFFFFF),
        navigatorObservers: [MonoidNavigatorObserver()],
        onGenerateRoute: (settings) => PageRouteBuilder<void>(
          settings: settings,
          pageBuilder: (context, _, __) => ColoredBox(
            color: const Color(0xFFFFFFFF),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: settings.name == '/'
                    ? [_Button('Open an order', () => Navigator.of(context).pushNamed('/order/:id'))]
                    : [
                        _Button('Buy', () => Monoid.event('purchase', 9.9)),
                        _Button('Back', () => Navigator.of(context).pop()),
                      ],
              ),
            ),
          ),
        ),
      );
}

class _Button extends StatelessWidget {
  const _Button(this.label, this.onTap);

  final String label;
  final void Function() onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(label, style: const TextStyle(color: Color(0xFF000000), fontSize: 17)),
          ),
        ),
      );
}
