import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/theme.dart';

/// Ob die App auf einem Fernseher läuft. Wird in `main` einmalig gesetzt.
bool isTv = false;

Future<bool> detectTv() async {
  if (!Platform.isAndroid) return false;
  try {
    return await const MethodChannel('denns/device')
            .invokeMethod<bool>('isTv') ??
        false;
  } on PlatformException {
    return false;
  }
}

/// Am Fernseher ein Rahmen um das, worauf die Fernbedienung steht. Sonst
/// unverändert.
class TvFrame extends StatefulWidget {
  const TvFrame({required this.child, this.radius = 14, super.key});

  final Widget child;
  final double radius;

  @override
  State<TvFrame> createState() => _TvFrameState();
}

class _TvFrameState extends State<TvFrame> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    if (!isTv) return widget.child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          border: Border.all(
            width: 3,
            color: _focused ? AppColors.cyan : Colors.transparent,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

/// Textfeld für die Fernbedienung: Es wird erst nur angewählt, die Tastatur
/// öffnet sich mit OK. Sonst ginge sie beim Durchlaufen jedes Feldes auf, und
/// die Pfeile blieben im Text hängen.
class TvInput extends StatefulWidget {
  const TvInput({required this.builder, this.autofocus = false, super.key});

  /// Baut das Textfeld. Es muss [focusNode] verwenden.
  final Widget Function(FocusNode focusNode, bool autofocus) builder;
  final bool autofocus;

  @override
  State<TvInput> createState() => _TvInputState();
}

class _TvInputState extends State<TvInput> {
  final _outer = FocusNode(debugLabel: 'TvInput');
  final _inner = FocusNode(debugLabel: 'TvInput Feld');

  @override
  void initState() {
    super.initState();
    _inner.addListener(_changed);
  }

  @override
  void dispose() {
    _inner.removeListener(_changed);
    _outer.dispose();
    _inner.dispose();
    super.dispose();
  }

  void _changed() {
    // Die Tastatur von Fire OS bleibt sonst stehen.
    if (isTv && !_inner.hasFocus) {
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    }
    if (mounted) setState(() {});
  }

  void _open() {
    if (_inner.hasFocus) {
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    } else {
      _inner.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!isTv) return widget.builder(_inner, widget.autofocus);
    _inner.skipTraversal = true;
    void move(TraversalDirection direction) {
      _outer.requestFocus();
      _outer.focusInDirection(direction);
    }

    return PopScope(
      // "Zurück" beendet beim Tippen nur das Tippen.
      canPop: !_inner.hasFocus,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _outer.requestFocus();
      },
      child: FocusableActionDetector(
        focusNode: _outer,
        autofocus: widget.autofocus,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _open();
              return null;
            },
          ),
        },
        onFocusChange: (focused) {
          if (focused) Scrollable.ensureVisible(context, alignment: 0.5);
          if (mounted) setState(() {});
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                move(TraversalDirection.down),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                move(TraversalDirection.up),
          },
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                width: 3,
                color: _outer.hasFocus ? AppColors.cyan : Colors.transparent,
              ),
            ),
            child: widget.builder(_inner, false),
          ),
        ),
      ),
    );
  }
}
