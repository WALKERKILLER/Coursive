import 'package:flutter_test/flutter_test.dart';

import '../tool/check_ui_strings.dart';

void main() {
  test('UI gate flags new visible literals and permits existing labels and protocol keys', () {
    const before = "void build() { Text('旧标签'); }";
    const after = r"""
void build() {
  // Text('注释');
  Text('旧标签');
  const Text('新增');
  IconButton(tooltip: '选择 ${pack.title}');
  Text(values['数据键']);
  Text(ready ? '完成' : l10n.waiting);
  send({'name': '内部数据'});
}
""";
    final errors = newLabels('lib/example.dart', before, after);
    expect(errors, hasLength(3));
    expect(errors.join('\n'), contains('新增'));
    expect(errors.join('\n'), contains('选择'));
    expect(errors.join('\n'), contains('完成'));
  });
}
