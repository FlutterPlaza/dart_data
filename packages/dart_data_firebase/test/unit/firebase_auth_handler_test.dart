import 'dart:convert';

import 'package:dart_data/dart_data.dart';
import 'package:dart_data_firebase/dart_data_firebase.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

FirebaseConfig _config() =>
    const FirebaseConfig(projectId: 'test-project', apiKey: 'test-key');

void main() {
  group('FirebaseAuthHandler', () {
    group('signInWithEmailPassword', () {
      test('sends email/password and returns AuthToken', () async {
        final handler = FirebaseAuthHandler(
          client: MockClient((request) async {
            expect(request.url.toString(), contains('signInWithPassword'));
            expect(request.url.toString(), contains('key=test-key'));

            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['email'], 'alice@example.com');
            expect(body['returnSecureToken'], true);

            return http.Response(
              jsonEncode({
                'idToken': 'id-tok',
                'refreshToken': 'ref-tok',
                'expiresIn': '3600',
              }),
              200,
            );
          }),
          config: _config(),
        );

        final token = await handler.signInWithEmailPassword(
          email: 'alice@example.com',
          password: 'secret',
        );
        expect(token.accessToken, 'id-tok');
        expect(token.refreshToken, 'ref-tok');
        expect(token.expiresAt, isNotNull);
      });

      test('throws FirebaseAuthException on failure', () async {
        final handler = FirebaseAuthHandler(
          client: MockClient((_) async {
            return http.Response(
              '{"error": {"message": "INVALID_PASSWORD"}}',
              400,
            );
          }),
          config: _config(),
        );

        expect(
          () => handler.signInWithEmailPassword(
            email: 'alice@example.com',
            password: 'wrong',
          ),
          throwsA(isA<FirebaseAuthException>()),
        );
      });
    });

    group('refreshToken', () {
      test('sends refresh token and returns new AuthToken', () async {
        final handler = FirebaseAuthHandler(
          client: MockClient((request) async {
            expect(request.url.toString(), contains('securetoken'));
            expect(request.body, contains('old-refresh'));

            return http.Response(
              jsonEncode({
                'id_token': 'new-id-tok',
                'refresh_token': 'new-ref-tok',
                'expires_in': '7200',
              }),
              200,
            );
          }),
          config: _config(),
        );

        final token = await handler.refreshToken(
          const AuthToken(accessToken: 'expired', refreshToken: 'old-refresh'),
        );
        expect(token.accessToken, 'new-id-tok');
        expect(token.refreshToken, 'new-ref-tok');
      });

      test('throws when no refresh token provided', () async {
        final handler = FirebaseAuthHandler(
          client: MockClient((_) async => http.Response('', 200)),
          config: _config(),
        );

        expect(
          () => handler.refreshToken(const AuthToken(accessToken: 'tok')),
          throwsA(isA<FirebaseAuthException>()),
        );
      });

      test('throws on server error', () async {
        final handler = FirebaseAuthHandler(
          client: MockClient((_) async {
            return http.Response('Error', 401);
          }),
          config: _config(),
        );

        expect(
          () => handler.refreshToken(
            const AuthToken(accessToken: 'tok', refreshToken: 'ref'),
          ),
          throwsA(isA<FirebaseAuthException>()),
        );
      });
    });
  });
}
