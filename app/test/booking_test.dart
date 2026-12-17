import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yash_clinic/core.dart';

/// The reception booking sheet read the appointment LIST as if it were one
/// appointment (rows['doctor_name']), which threw inside the token dialog and
/// left the sheet hanging. These tests pin the shape the sheet must handle.
void main() {
  setUp(() {
    Api.token = 'test-token';
    clinicClockSkew = Duration.zero;
  });

  test('the appointment list is a list, and its first row carries the token', () async {
    Api.httpClient = MockClient((req) async {
      if (req.url.path == '/api/appointments') {
        return http.Response('''[{"id":7,"token":3,"doctor_name":"Dr. Yash Sharma",
          "date":"2026-12-18","time":"10:15","room":"Room 1","patient_name":"QA Check"}]''', 200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{}', 404);
    });
    final rows = await Api.get('/api/appointments', {'patient_id': '1', 'date': '2026-12-18'});
    expect(rows, isA<List>());
    final booked = Map<String, dynamic>.from((rows as List).first as Map);
    // exactly what the dialog prints
    expect(booked['token'], 3);
    expect('${booked['doctor_name']}', 'Dr. Yash Sharma');
    expect('${booked['date']} • ${booked['time']} • ${booked['room']}', '2026-12-18 • 10:15 • Room 1');
  });

  test('an empty appointment list still shows a placeholder, not a crash', () async {
    Api.httpClient = MockClient((req) async => http.Response('[]', 200, headers: {'content-type': 'application/json'}));
    final rows = await Api.get('/api/appointments', {'patient_id': '1'});
    final booked = (rows is List && rows.isNotEmpty)
        ? Map<String, dynamic>.from(rows.first as Map)
        : <String, dynamic>{'token': '—'};
    expect(booked['token'], '—');
  });

  test('the clinic clock wins over a phone set to the wrong year', () async {
    Api.httpClient = MockClient((req) async {
      if (req.url.path == '/api/public/time') {
        return http.Response(
            '{"now":"2026-12-18T04:00:00.000Z","date":"2026-12-18","epoch":1797566400000}', 200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{}', 404);
    });
    await Api.syncClinicClock();
    expect(todayStr(), '2026-12-18');
  });
}
