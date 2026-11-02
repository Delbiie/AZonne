import 'package:flutter/widgets.dart';

/// What a future settled with, remembered against the future itself.
class _Settled {
  const _Settled.value(this.value)
      : error = null,
        stackTrace = null;
  const _Settled.error(this.error, this.stackTrace) : value = null;
  final Object? value;
  final Object? error;
  final StackTrace? stackTrace;
}

final Expando<_Settled> _settled = Expando<_Settled>('settled');

/// Remembers what [future] settles with, so a [SettledFutureBuilder] made
/// after that builds its result on its very first frame. Returns [future].
Future<T> track<T>(Future<T> future) {
  if (_settled[future] == null) {
    future.then<void>(
      (v) => _settled[future] = _Settled.value(v),
      onError: (Object e, StackTrace s) =>
          _settled[future] = _Settled.error(e, s),
    );
  }
  return future;
}

/// The snapshot of a future that has already settled, or null.
AsyncSnapshot<T>? settledSnapshot<T>(Future<T>? future) {
  if (future == null) return null;
  final s = _settled[future];
  if (s == null) return null;
  return s.error != null
      ? AsyncSnapshot<T>.withError(
          ConnectionState.done, s.error!, s.stackTrace ?? StackTrace.empty)
      : AsyncSnapshot<T>.withData(ConnectionState.done, s.value as T);
}

/// A [FutureBuilder] that knows futures it has seen settle.
///
/// Flutter's [FutureBuilder] always builds one `waiting` frame, even for a
/// future that finished long ago. In a lazy list that is what a row
/// scrolled back into view does: it shows its placeholder for a frame, then
/// its content, its height changes above the viewport and the list jumps.
/// This builder starts at `done` for any future it (or [track]) has seen
/// settle, so a row comes back exactly as it left.
class SettledFutureBuilder<T> extends StatefulWidget {
  const SettledFutureBuilder({
    required this.future,
    required this.builder,
    this.initialData,
    super.key,
  });

  final Future<T>? future;
  final AsyncWidgetBuilder<T> builder;
  final T? initialData;

  @override
  State<SettledFutureBuilder<T>> createState() =>
      _SettledFutureBuilderState<T>();
}

class _SettledFutureBuilderState<T> extends State<SettledFutureBuilder<T>> {
  Object? _activeCallbackIdentity;
  late AsyncSnapshot<T> _snapshot;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialData == null
        ? AsyncSnapshot<T>.nothing()
        : AsyncSnapshot<T>.withData(
            ConnectionState.none, widget.initialData as T);
    _subscribe();
  }

  @override
  void didUpdateWidget(SettledFutureBuilder<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.future == widget.future) return;
    if (_activeCallbackIdentity != null) {
      _unsubscribe();
      _snapshot = _snapshot.inState(ConnectionState.none);
    }
    _subscribe();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _snapshot);

  @override
  void dispose() {
    _unsubscribe();
    super.dispose();
  }

  void _subscribe() {
    final future = widget.future;
    if (future == null) return;
    final known = settledSnapshot<T>(future);
    if (known != null) {
      _snapshot = known;
      return;
    }
    final callbackIdentity = Object();
    _activeCallbackIdentity = callbackIdentity;
    track<T>(future).then<void>((T data) {
      if (_activeCallbackIdentity == callbackIdentity) {
        setState(() =>
            _snapshot = AsyncSnapshot<T>.withData(ConnectionState.done, data));
      }
    }, onError: (Object error, StackTrace stackTrace) {
      if (_activeCallbackIdentity == callbackIdentity) {
        setState(() => _snapshot = AsyncSnapshot<T>.withError(
            ConnectionState.done, error, stackTrace));
      }
    });
    _snapshot = _snapshot.inState(ConnectionState.waiting);
  }

  void _unsubscribe() => _activeCallbackIdentity = null;
}
