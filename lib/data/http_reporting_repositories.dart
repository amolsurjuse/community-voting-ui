import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/storage/secure_store.dart';
import '../domain/models/activity.dart';
import '../domain/models/analytics.dart';
import '../domain/models/results.dart';
import '../domain/repositories.dart';

class _VotingHttp {
  _VotingHttp(this.base, this.store, this.client);
  final Uri base;
  final SecureStore store;
  final http.Client client;

  Future<Map<String, String>> headers() async {
    final token = await store.read(SecureKey.organizerAuthToken);
    if (token == null)
      throw const RepositoryException('Session expired. Sign in again.');
    return {
      'content-type': 'application/json',
      'authorization': 'Bearer $token'
    };
  }

  Future<dynamic> request(String path, {String method = 'GET'}) async {
    final uri = base.resolve(path);
    final response = method == 'POST'
        ? await client.post(uri, headers: await headers())
        : method == 'PATCH'
            ? await client.patch(uri, headers: await headers())
            : await client.get(uri, headers: await headers());
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RepositoryException(
          'The server rejected the request (${response.statusCode}).',
          isNetwork: response.statusCode >= 500);
    }
    return response.body.isEmpty ? null : jsonDecode(response.body);
  }
}

class HttpResultsRepository implements ResultsRepository {
  HttpResultsRepository(
      {required Uri gatewayBaseUri,
      required SecureStore secureStore,
      required http.Client client})
      : _http = _VotingHttp(gatewayBaseUri, secureStore, client);
  final _VotingHttp _http;

  @override
  Stream<ResultsSnapshot> watchResults(String eventId) async* {
    while (true) {
      final value =
          await _http.request('/community-voting/v1/events/$eventId/results')
              as Map<String, dynamic>;
      yield ResultsSnapshot(
        eventId: value['eventId'] as String,
        totalBallots: value['totalBallots'] as int,
        tallies: (value['tallies'] as List).map((item) {
          final tally = item as Map<String, dynamic>;
          return CandidateTally(
              candidateId: tally['candidateId'] as String,
              votes: tally['votes'] as int);
        }).toList(growable: false),
        updatedAt: DateTime.parse(value['updatedAt'] as String),
        isFinal: value['isFinal'] as bool? ?? false,
        belowThreshold: value['belowThreshold'] as bool? ?? false,
      );
      await Future<void>.delayed(const Duration(seconds: 10));
    }
  }
}

class HttpAnalyticsRepository implements AnalyticsRepository {
  HttpAnalyticsRepository(
      {required Uri gatewayBaseUri,
      required SecureStore secureStore,
      required http.Client client})
      : _http = _VotingHttp(gatewayBaseUri, secureStore, client);
  final _VotingHttp _http;

  @override
  Future<EventAnalytics> summary(String eventId) async {
    final value =
        await _http.request('/community-voting/v1/events/$eventId/analytics')
            as Map<String, dynamic>;
    return EventAnalytics(
      eventId: value['eventId'] as String,
      acceptedBallots: value['acceptedBallots'] as int,
      participationByHour: (value['participationByHour'] as List).cast<int>(),
      verificationStarted: value['verificationStarted'] as int,
      verificationCompleted: value['verificationCompleted'] as int,
      failedVerificationAttempts: value['failedVerificationAttempts'] as int,
      suspiciousIndicators:
          (value['suspiciousIndicators'] as List).cast<String>(),
      platformSplit: (value['platformSplit'] as Map<String, dynamic>)
          .map((key, value) => MapEntry(key, (value as num).toDouble())),
    );
  }

  @override
  Future<void> requestExport(String eventId) => _http
      .request('/community-voting/v1/events/$eventId/exports', method: 'POST');
}

class HttpActivityRepository implements ActivityRepository {
  HttpActivityRepository(
      {required Uri gatewayBaseUri,
      required SecureStore secureStore,
      required http.Client client})
      : _http = _VotingHttp(gatewayBaseUri, secureStore, client);
  final _VotingHttp _http;

  @override
  Stream<List<ActivityItem>> watchActivity() async* {
    while (true) {
      final values =
          await _http.request('/community-voting/v1/activity') as List;
      yield values.map((item) {
        final value = item as Map<String, dynamic>;
        return ActivityItem(
          id: value['id'] as String,
          kind: ActivityKind.values.firstWhere(
              (kind) => _snake(kind.name) == value['kind'],
              orElse: () => ActivityKind.eventOpened),
          title: value['title'] as String,
          body: value['body'] as String,
          occurredAt: DateTime.parse(value['occurredAt'] as String),
          eventId: (value['eventId'] as String?)?.isEmpty == true
              ? null
              : value['eventId'] as String?,
          read: value['read'] as bool? ?? false,
        );
      }).toList(growable: false);
      await Future<void>.delayed(const Duration(seconds: 15));
    }
  }

  @override
  Future<void> markAllRead() =>
      _http.request('/community-voting/v1/activity/read', method: 'PATCH');

  static String _snake(String value) => value
      .replaceAllMapped(
          RegExp(r'([a-z])([A-Z])'), (match) => '${match[1]}_${match[2]}')
      .toUpperCase();
}
