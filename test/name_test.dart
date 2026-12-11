import 'package:flutter_test/flutter_test.dart';
import 'package:editor_jisan_outreach_engine/core/mailer.dart';

void main() {
  test('smart first name', () {
    final cases = {'Sarah Lee': 'Sarah', 'Dr. Sarah Lee': 'Sarah', 'JOHN SMITH': 'John', "sarah-jane o'neil": 'Sarah-Jane', 'McKenzie Ray': 'McKenzie',
      'Bright Media Studio': '', 'info@abc.com': '', '': '', 'J. Robert Smith': 'Robert', '🎬 Alex Kim': 'Alex', 'José García': 'José', 'Coach Mike': 'Mike'};
    cases.forEach((k, v) => expect(smartFirstName(k), v, reason: k));
    expect(parsePlaceholders('{Hi|Hey} {{first_name}},', clientName: 'Bright Media Studio').endsWith('there,'), true);
  });
}
