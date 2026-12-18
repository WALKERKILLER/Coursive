import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../fabric_context.dart';
import '../fabric_parser.dart';

Widget fabricCheck(BuildContext context, FabricBinding view) {
  final colors = Theme.of(context).colorScheme;
  final questions = fabricQuestions(view.block);
  if (questions.isEmpty) return Text(view.block.body);
  Widget item(int i) {
    final q = questions[i];
    final key = 'pick$i';
    final pick = view.read(key);
    final options = q.choices;
    final selected = int.tryParse(pick ?? '');
    final correct = options.isEmpty
        ? pick?.trim().toLowerCase() == q.answer.toLowerCase()
        : (q.correct == null
              ? selected != null &&
                    selected >= 0 &&
                    q.answer == options.elementAtOrNull(selected)
              : pick == '${q.correct}');
    final ink = correct ? colors.onPrimaryContainer : colors.onErrorContainer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: Space.md,
              backgroundColor: colors.secondaryContainer,
              child: Text(
                '${i + 1}',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: colors.onSecondaryContainer),
              ),
            ),
            const SizedBox(width: Space.sm),
            Expanded(child: view.markdown(q.prompt)),
          ],
        ),
        const SizedBox(height: Space.sm),
        if (options.isEmpty && q.answer.isNotEmpty)
          _ResponseField(
            key: ValueKey((view.block.hash, i)),
            initial: pick,
            submit: (v) => view.set(key, v),
          )
        else
          for (var j = 0; j < options.length; j++)
            InkWell(
              onTap: () => view.set(key, '$j'),
              child: Container(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimension,
                ),
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Row(
                  children: [
                    Icon(
                      pick == '$j'
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: pick == '$j'
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: Space.sm),
                    Expanded(child: view.markdown(options[j])),
                  ],
                ),
              ),
            ),
        if (pick != null && q.answer.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(
              color: correct ? colors.primaryContainer : colors.errorContainer,
              borderRadius: Corners.all(Corners.sm),
            ),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: ink),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        correct
                            ? Icons.check_circle_outline_rounded
                            : Icons.info_outline_rounded,
                        size: 18,
                        color: correct
                            ? colors.onPrimaryContainer
                            : colors.onErrorContainer,
                      ),
                      const SizedBox(width: Space.sm),
                      Expanded(
                        child: Text(
                          correct ? l10n.fabricCorrect : l10n.fabricIncorrect,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(color: ink),
                        ),
                      ),
                    ],
                  ),
                  if (!correct || q.why.isNotEmpty)
                    const SizedBox(height: Space.xs),
                  if (!correct) view.markdown(q.answer),
                  if (q.why.isNotEmpty) view.markdown(q.why),
                ],
              ),
            ),
          ),
        if (i < 2 && i + 1 < questions.length) const Divider(height: Space.xxl),
      ],
    );
  }

  return Column(
    children: [for (var i = 0; i < questions.length && i < 3; i++) item(i)],
  );
}

class _ResponseField extends StatefulWidget {
  const _ResponseField({
    super.key,
    required this.initial,
    required this.submit,
  });
  final String? initial;
  final ValueChanged<String> submit;
  @override
  State<_ResponseField> createState() => _ResponseFieldState();
}

class _ResponseFieldState extends State<_ResponseField> {
  late final input = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void submit() {
    final value = input.text.trim();
    if (value.isNotEmpty) widget.submit(value);
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: input,
    maxLength: 100,
    decoration: InputDecoration(
      hintText: l10n.fabricAnswer,
      counterText: '',
      suffixIcon: IconButton(
        tooltip: l10n.fabricSubmit,
        onPressed: submit,
        icon: const Icon(Icons.send_rounded),
      ),
    ),
    onFieldSubmitted: (_) => submit(),
  );
}
