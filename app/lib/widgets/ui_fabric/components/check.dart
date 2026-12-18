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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        view.markdown('${i + 1}. ${q.prompt}'),
        if (options.isEmpty && q.answer.isNotEmpty)
          TextFormField(
            initialValue: pick,
            maxLength: 100,
            decoration: InputDecoration(labelText: l10n.fabricAnswer),
            onFieldSubmitted: (v) => view.set(key, v),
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
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      correct ? Icons.check_circle_outline : Icons.info_outline,
                      size: 18,
                      color: correct
                          ? colors.onPrimaryContainer
                          : colors.onErrorContainer,
                    ),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Text(
                        correct ? l10n.fabricCorrect : l10n.fabricIncorrect,
                        style: Theme.of(context).textTheme.titleSmall,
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
        if (i + 1 < questions.length) const Divider(),
      ],
    );
  }

  return Column(
    children: [for (var i = 0; i < questions.length && i < 3; i++) item(i)],
  );
}
