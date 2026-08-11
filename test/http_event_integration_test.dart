import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pulsevote/core/storage/secure_store.dart';
import 'package:pulsevote/data/http_event_repository.dart';
import 'package:pulsevote/data/http_reporting_repositories.dart';

void main() {
  final eventJson = '''{
    "id":"11111111-1111-1111-1111-111111111111","publicId":"public-vote","title":"Public vote",
    "shortDescription":"Choose","longDescription":"Choose one","organizerName":"PulseVote",
    "visibility":"PUBLIC","verificationLevel":"INSTALLATION","resultVisibility":"LIVE","status":"OPEN",
    "startsAt":"2026-08-11T12:00:00Z","endsAt":"2026-08-12T12:00:00Z","rulesVersion":1,"candidateVersion":1,
    "category":"COMMUNITY","totalBallots":2,"minResultThreshold":0,"createdAt":"2026-08-11T10:00:00Z",
    "rules":{"ballotType":"SINGLE","minSelections":1,"maxSelections":1,"requireFullRanking":false},
    "candidates":[{"id":"22222222-2222-2222-2222-222222222222","name":"Option A","order":0,"active":true}]
  }''';

  test('public event response maps to the domain contract', () async {
    final repository = HttpEventRepository(
      gatewayBaseUri: Uri.parse('https://gateway.example'),
      secureStore: InMemorySecureStore(),
      client: MockClient((request) async {
        expect(
            request.url.path, '/community-voting/v1/public/events/public-vote');
        return http.Response(eventJson, 200,
            headers: {'content-type': 'application/json'});
      }),
    );

    final event = await repository.getByPublicId('public-vote');
    expect(event?.title, 'Public vote');
    expect(event?.totalBallots, 2);
    expect(event?.candidates.single.name, 'Option A');
  });

  test('organizer requests carry the dedicated bearer session', () async {
    final store = InMemorySecureStore();
    await store.write(SecureKey.organizerAuthToken, 'community-token');
    final repository = HttpEventRepository(
      gatewayBaseUri: Uri.parse('https://gateway.example'),
      secureStore: store,
      client: MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer community-token');
        return http.Response('[$eventJson]', 200,
            headers: {'content-type': 'application/json'});
      }),
    );

    final events = await repository.watchOrganizerEvents().first;
    expect(events.single.publicId, 'public-vote');
  });

  test('results response maps aggregate server values', () async {
    final store = InMemorySecureStore();
    await store.write(SecureKey.organizerAuthToken, 'community-token');
    final repository = HttpResultsRepository(
      gatewayBaseUri: Uri.parse('https://gateway.example'),
      secureStore: store,
      client: MockClient((request) async => http.Response(
            '{"eventId":"11111111-1111-1111-1111-111111111111","totalBallots":2,'
            '"tallies":[{"candidateId":"22222222-2222-2222-2222-222222222222","votes":2}],'
            '"updatedAt":"2026-08-11T12:00:00Z","isFinal":false,"belowThreshold":false}',
            200,
            headers: {'content-type': 'application/json'},
          )),
    );

    final snapshot = await repository
        .watchResults('11111111-1111-1111-1111-111111111111')
        .first;
    expect(snapshot.totalBallots, 2);
    expect(snapshot.tallies.single.votes, 2);
  });
}
