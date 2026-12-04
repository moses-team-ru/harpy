import 'dart:async';

import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

void main() {
  test('toMap exports a detached top-level configuration map', () {
    final config = Configuration.fromMap({})
      ..set('fixture.label', 'enabled')
      ..set('fixture_enabled', true);
    final exported = config.toMap();

    expect(exported['fixture'], containsPair('label', 'enabled'));
    expect(exported['fixture_enabled'], isTrue);
    exported['fixture_enabled'] = false;
    expect(config.get<bool>('fixture_enabled'), isTrue);
  });

  test('printConfig hides secrets in both objects and lists', () {
    final config = Configuration.fromMap({})
      ..set('fixture.port', 12345)
      ..set('fixture.credentials', [
        {'password': 'fixture-list-secret', 'username': 'fixture-user'},
      ])
      ..set('fixture.secret', {'value': 'fixture-structured-secret'});
    final messages = <String>[];

    runZoned(
      config.printConfig,
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, message) => messages.add(message),
      ),
    );

    final output = messages.join('\n');
    expect(output, contains('port: 12345'));
    expect(output, contains('username: fixture-user'));
    expect(output, contains('password: [HIDDEN]'));
    expect(output, contains('secret: [HIDDEN]'));
    expect(output, isNot(contains('fixture-list-secret')));
    expect(output, isNot(contains('fixture-structured-secret')));
  });
}
