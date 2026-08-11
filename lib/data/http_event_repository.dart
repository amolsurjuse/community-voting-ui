import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/models/candidate.dart';
import '../domain/models/enums.dart';
import '../domain/models/event.dart';
import '../domain/repositories.dart';
import '../core/storage/secure_store.dart';

/// Participant event reads use the service API. Unsupported server operations
/// fail explicitly instead of silently returning seeded mock data.
class HttpEventRepository implements EventRepository {
  HttpEventRepository({
    required Uri gatewayBaseUri,
    required SecureStore secureStore,
    http.Client? client,
  })  : _baseUri = gatewayBaseUri,
        _secureStore = secureStore,
        _client = client ?? http.Client();

  final Uri _baseUri;
  final SecureStore _secureStore;
  final http.Client _client;

  @override
  Future<VotingEvent?> getByPublicId(String publicId) async {
    final response = await _client.get(
      _baseUri.resolve('/community-voting/v1/public/events/$publicId'),
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RepositoryException(
        'The event could not be loaded (${response.statusCode}).',
        isNetwork: response.statusCode >= 500,
      );
    }
    return _event(jsonDecode(response.body) as Map<String, dynamic>);
  }

  VotingEvent _event(Map<String, dynamic> value) {
    final rules = value['rules'] as Map<String, dynamic>;
    final candidates = value['candidates'] as List<dynamic>;
    return VotingEvent(
      id: value['id'] as String,
      publicId: value['publicId'] as String,
      title: value['title'] as String,
      shortDescription: value['shortDescription'] as String? ?? '',
      longDescription: value['longDescription'] as String? ?? '',
      organizerName: value['organizerName'] as String,
      category: _category(value['category'] as String? ?? 'COMMUNITY'),
      coverSeed: value['coverSeed'] as int? ?? 0,
      coverEmoji: value['coverEmoji'] as String? ?? '',
      location: value['location'] as String? ?? '',
      language: value['language'] as String? ?? 'English',
      organizerVerified: value['organizerVerified'] as bool? ?? false,
      visibility: _visibility(value['visibility'] as String),
      verificationLevel: _verification(value['verificationLevel'] as String),
      resultVisibility: _resultVisibility(value['resultVisibility'] as String),
      status: _status(value['status'] as String),
      startsAt: DateTime.tryParse(value['startsAt'] as String? ?? ''),
      endsAt: DateTime.tryParse(value['endsAt'] as String? ?? ''),
      totalBallots: value['totalBallots'] as int? ?? 0,
      minResultThreshold: value['minResultThreshold'] as int? ?? 0,
      timeZone: value['timeZone'] as String? ?? 'UTC',
      createdAt: DateTime.tryParse(value['createdAt'] as String? ?? ''),
      rules: VotingRules(
        ballotType: _ballotType(rules['ballotType'] as String),
        minSelections: rules['minSelections'] as int,
        maxSelections: rules['maxSelections'] as int,
        requireFullRanking: rules['requireFullRanking'] as bool,
      ),
      candidates: candidates.map((item) {
        final candidate = item as Map<String, dynamic>;
        return Candidate(
          id: candidate['id'] as String,
          name: candidate['name'] as String,
          order: candidate['order'] as int,
          active: candidate['active'] as bool,
          subtitle: candidate['subtitle'] as String? ?? '',
          description: candidate['description'] as String? ?? '',
          organization: candidate['organization'] as String? ?? '',
          organizerNotes: candidate['organizerNotes'] as String? ?? '',
          colorSeed: candidate['colorSeed'] as int? ?? 0,
        );
      }).toList(growable: false),
    );
  }

  EventVisibility _visibility(String value) => switch (value) {
        'PUBLIC' => EventVisibility.public,
        'UNLISTED' => EventVisibility.unlisted,
        _ => EventVisibility.private,
      };

  VerificationLevel _verification(String value) => switch (value) {
        'PHONE' => VerificationLevel.phone,
        'INVITATION' => VerificationLevel.invitation,
        'ORGANIZER_APPROVAL' => VerificationLevel.organizerApproval,
        'ATTESTED_INSTALLATION' => VerificationLevel.verifiedInstall,
        _ => VerificationLevel.basicInstall,
      };

  ResultVisibility _resultVisibility(String value) => switch (value) {
        'LIVE' => ResultVisibility.live,
        'AFTER_VOTE' => ResultVisibility.afterVote,
        'ORGANIZER_ONLY' => ResultVisibility.organizerOnly,
        _ => ResultVisibility.afterClose,
      };

  EventStatus _status(String value) => switch (value) {
        'DRAFT' => EventStatus.draft,
        'SCHEDULED' => EventStatus.scheduled,
        'OPEN' => EventStatus.open,
        'ARCHIVED' => EventStatus.archived,
        _ => EventStatus.closed,
      };

  BallotType _ballotType(String value) => switch (value) {
        'SINGLE' => BallotType.singleChoice,
        'MULTIPLE' => BallotType.multipleChoice,
        'RANKED' => BallotType.rankedChoice,
        _ => BallotType.score,
      };

  EventCategory _category(String value) => EventCategory.values.firstWhere(
        (item) => item.name.toUpperCase() == value,
        orElse: () => EventCategory.community,
      );

  @override
  Future<VotingEvent> archive(String eventId) => _action(eventId, 'archive');
  @override
  Future<VotingEvent> close(String eventId) => _action(eventId, 'close');
  @override
  Future<List<VotingEvent>> closingSoon() => _publicList('closing-soon');
  @override
  Future<
      List<
          VotingEvent>> discover(DiscoverFilters filters, {int page = 0}) => _list(
      '/community-voting/v1/public/events?query=${Uri.encodeQueryComponent(filters.query)}&page=$page');
  @override
  Future<VotingEvent> duplicate(String eventId) =>
      _action(eventId, 'duplicate');
  @override
  Future<List<VotingEvent>> newlyPublished() => _publicList('newly-published');
  @override
  Future<VotingEvent> publish(String eventId) => _action(eventId, 'publish');
  @override
  Future<VotingEvent?> redeemInvitation(String token) async {
    final response = await _client.get(_baseUri.resolve(
        '/community-voting/v1/public/invitations/${Uri.encodeComponent(token)}'));
    if (response.statusCode == 404) return null;
    return _event(_decode(response));
  }

  @override
  Future<VotingEvent> saveDraft(VotingEvent draft) async {
    final headers = await _headers();
    var response = await _client.put(
        _baseUri.resolve('/community-voting/v1/events/${draft.id}'),
        headers: headers,
        body: jsonEncode(_eventJson(draft)));
    if (response.statusCode == 404) {
      response = await _client.post(
          _baseUri.resolve('/community-voting/v1/events'),
          headers: headers,
          body: jsonEncode(_eventJson(draft)));
    }
    return _event(_decode(response));
  }

  @override
  Future<List<VotingEvent>> trending() => _publicList('trending');
  @override
  Stream<List<VotingEvent>> watchOrganizerEvents() async* {
    while (true) {
      yield await _list('/community-voting/v1/events', authenticated: true);
      await Future<void>.delayed(const Duration(seconds: 15));
    }
  }

  Future<VotingEvent> _action(String id, String action) async {
    final response = await _client.post(
        _baseUri.resolve('/community-voting/v1/events/$id/$action'),
        headers: await _headers());
    return _event(_decode(response));
  }

  Future<List<VotingEvent>> _publicList(String collection) =>
      _list('/community-voting/v1/public/events/$collection');

  Future<List<VotingEvent>> _list(String path,
      {bool authenticated = false}) async {
    final response = await _client.get(_baseUri.resolve(path),
        headers: authenticated ? await _headers() : null);
    final decoded = _decodeList(response);
    return decoded.map(_event).toList(growable: false);
  }

  Future<Map<String, String>> _headers() async {
    final token = await _secureStore.read(SecureKey.organizerAuthToken);
    if (token == null)
      throw const RepositoryException('Session expired. Sign in again.');
    return {
      'content-type': 'application/json',
      'authorization': 'Bearer $token'
    };
  }

  Map<String, dynamic> _decode(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RepositoryException(
          'The server rejected the request (${response.statusCode}).',
          isNetwork: response.statusCode >= 500);
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  List<Map<String, dynamic>> _decodeList(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RepositoryException(
          'The server rejected the request (${response.statusCode}).',
          isNetwork: response.statusCode >= 500);
    }
    return (jsonDecode(response.body) as List).cast<Map<String, dynamic>>();
  }

  Map<String, dynamic> _eventJson(VotingEvent event) => {
        'id': event.id,
        'publicId': event.publicId,
        'title': event.title,
        'shortDescription': event.shortDescription,
        'longDescription': event.longDescription,
        'organizerName': event.organizerName,
        'visibility': event.visibility.name,
        'verificationLevel': _verificationJson(event.verificationLevel),
        'resultVisibility': event.resultVisibility.name,
        'category': event.category.name,
        'coverSeed': event.coverSeed,
        'coverEmoji': event.coverEmoji,
        'location': event.location,
        'language': event.language,
        'startsAt': event.startsAt?.toUtc().toIso8601String(),
        'endsAt': event.endsAt?.toUtc().toIso8601String(),
        'minResultThreshold': event.minResultThreshold,
        'timeZone': event.timeZone,
        'rules': {
          'ballotType': event.rules.ballotType.name,
          'minSelections': event.rules.minSelections,
          'maxSelections': event.rules.maxSelections,
          'requireFullRanking': event.rules.requireFullRanking
        },
        'candidates': event.candidates
            .map((c) => {
                  'id': c.id,
                  'name': c.name,
                  'subtitle': c.subtitle,
                  'description': c.description,
                  'organization': c.organization,
                  'organizerNotes': c.organizerNotes,
                  'colorSeed': c.colorSeed,
                  'order': c.order,
                  'active': c.active
                })
            .toList(),
      };

  String _verificationJson(VerificationLevel value) => switch (value) {
        VerificationLevel.basicInstall => 'INSTALLATION',
        VerificationLevel.verifiedInstall => 'ATTESTED_INSTALLATION',
        VerificationLevel.phone => 'PHONE',
        VerificationLevel.invitation => 'INVITATION',
        VerificationLevel.organizerApproval => 'ORGANIZER_APPROVAL',
      };
}
