import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'study_transform.dart';

/// Applies the session in the child's local coordinates. The child remains
/// mounted through selection, movement and release, including PDF readers.
class TransientTransformLayer extends SingleChildRenderObjectWidget {
  const TransientTransformLayer({
    super.key,
    required this.session,
    required this.origin,
    required super.child,
    this.card = false,
  });

  final StudyTransformSession? session;
  final Offset origin;
  final bool card;

  @override
  RenderTransform createRenderObject(BuildContext context) =>
      _PreviewTransform(session, origin, card);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderTransform renderObject,
  ) {
    (renderObject as _PreviewTransform).bind(session, origin, card);
  }
}

class _PreviewTransform extends RenderTransform {
  _PreviewTransform(this.session, this.worldOrigin, this.card)
    : super(transform: Matrix4.identity());

  StudyTransformSession? session;
  Offset worldOrigin;
  bool card;

  void bind(StudyTransformSession? next, Offset at, bool isCard) {
    if (session == next && worldOrigin == at && card == isCard) return;
    if (attached) session?.removeListener(_sync);
    session = next;
    worldOrigin = at;
    card = isCard;
    if (attached) session?.addListener(_sync);
    _sync();
  }

  void _sync() {
    transform =
        session?.localMatrix(worldOrigin, card: card) ?? Matrix4.identity();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    session?.addListener(_sync);
    _sync();
  }

  @override
  void detach() {
    session?.removeListener(_sync);
    super.detach();
  }
}
