import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../fabric_context.dart';
import '../fabric_parser.dart';

class FabricQuestion {
  FabricQuestion(this.prompt);
  final String prompt;
  final choices = <String>[];
  String answer = '', why = '';
  int? correct;
}

List<FabricQuestion> fabricQuestions(FabricBlock block) {
  final questions = <FabricQuestion>[];
  for (final (key, text) in block.fields) {
    if (key == 'q') {
      questions.add(FabricQuestion(text));
      continue;
    }
    final q = questions.lastOrNull;
    if (q == null) continue;
    switch (key) {
      case 'a':
        for (final option in text.split('|').map((s) => s.trim())) {
          if (option.startsWith('*')) {
            q.correct = q.choices.length;
            q.answer = option.substring(1).trim();
          }
          q.choices.add(option.replaceFirst(RegExp(r'^\*\s*'), ''));
        }
      case 'answer':
        q.answer = text;
      case 'why':
        q.why = text;
    }
  }
  return questions;
}

Widget fabricCheck(FabricBinding view) {
  final questions = fabricQuestions(view.block);
  if (questions.isEmpty) return Text(view.block.body);
  Widget item(int i) {
    final q = questions[i];
    final key = 'pick$i';
    final pick = view.read(key);
    final options = q.choices;
    final correct = options.isEmpty
        ? pick?.trim().toLowerCase() == q.answer.toLowerCase()
        : (q.correct == null
              ? q.answer ==
                    options.elementAtOrNull(int.tryParse(pick ?? '') ?? -1)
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
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Row(
                  children: [
                    Icon(
                      pick == '$j'
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    const SizedBox(width: Space.sm),
                    Expanded(child: view.markdown(options[j])),
                  ],
                ),
              ),
            ),
        if (pick != null && q.answer.isNotEmpty) ...[
          Text(correct ? l10n.fabricCorrect : l10n.fabricIncorrect),
          if (!correct) view.markdown(q.answer),
          if (q.why.isNotEmpty) view.markdown(q.why),
        ],
      ],
    );
  }

  return Column(
    children: [for (var i = 0; i < questions.length && i < 3; i++) item(i)],
  );
}
