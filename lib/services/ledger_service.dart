import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

class LedgerTransactionDetails {
  final String txHash;
  final int blockNumber;
  final DateTime timestamp;
  final String network;
  final int confirmations;
  final bool isConfirmed;

  const LedgerTransactionDetails({
    required this.txHash,
    required this.blockNumber,
    required this.timestamp,
    required this.network,
    required this.confirmations,
    required this.isConfirmed,
  });
}

abstract class LedgerService {
  /// [idToken] is the caller's Firebase ID token, not a raw uid — the
  /// relay backend verifies it server-side and derives the uid itself.
  /// The client never asserts its own identity to the chain.
  Future<String> anchorAttendance({
    required String idToken,
    required DateTime timestamp,
    required String type,
  });

  Future<LedgerTransactionDetails> getTransactionDetails(String txHash);
}

/// Mock Ledger Service — used until a relay-service + deployed contract
/// are available (AppConstants.useMockLedger). Generates deterministic
/// SHA-256 mock transaction hashes; nothing here touches a real chain.
class MockLedgerService implements LedgerService {
  final String networkName;

  MockLedgerService({this.networkName = 'Ethereum Sepolia (Mock)'});

  @override
  Future<String> anchorAttendance({
    required String idToken,
    required DateTime timestamp,
    required String type,
  }) async {
    await Future.delayed(const Duration(milliseconds: 300));
    final payload = '$idToken:${timestamp.toIso8601String()}:$type';
    final bytes = utf8.encode(payload);
    final digest = sha256.convert(bytes);
    return '0x${digest.toString().substring(0, 40)}';
  }

  @override
  Future<LedgerTransactionDetails> getTransactionDetails(String txHash) async {
    await Future.delayed(const Duration(milliseconds: 200));
    return LedgerTransactionDetails(
      txHash: txHash,
      blockNumber: 4892104,
      timestamp: DateTime.now().subtract(const Duration(minutes: 42)),
      network: networkName,
      confirmations: 12,
      isConfirmed: true,
    );
  }
}

/// Real implementation. Talks to the Node/Express relay in
/// `relay-service/` (see relay-service/src/index.js), which verifies the
/// Firebase ID token server-side and submits `anchorAttendance` to the
/// deployed Attendance.sol contract on Sepolia.
///
/// Requires:
/// - relay-service running and reachable at [baseUrl]
/// - relay-service's CONTRACT_ADDRESS pointed at a contract deployed from
///   blockchain/src/Attendance.sol (see blockchain/README.md)
///
/// [baseUrl] examples:
/// - Android emulator -> host machine: http://10.0.2.2:3000
/// - iOS simulator / web / desktop -> http://localhost:3000
/// - a real device or deployed relay -> its actual https URL
class RelayLedgerService implements LedgerService {
  final String baseUrl;
  final http.Client _client;

  RelayLedgerService({required this.baseUrl, http.Client? client})
      : _client = client ?? http.Client();

  @override
  Future<String> anchorAttendance({
    required String idToken,
    required DateTime timestamp,
    required String type,
  }) async {
    final uri = Uri.parse('$baseUrl/anchor');
    final response = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $idToken',
          },
          body: jsonEncode({
            'type': type,
            'timestamp': timestamp.millisecondsSinceEpoch ~/ 1000,
          }),
        )
        .timeout(const Duration(seconds: 30));

    final body = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      throw LedgerException(
        statusCode: response.statusCode,
        message: body['error'] as String? ?? 'Ledger anchor failed (${response.statusCode})',
      );
    }

    return body['txHash'] as String;
  }

  @override
  Future<LedgerTransactionDetails> getTransactionDetails(String txHash) async {
    final uri = Uri.parse('$baseUrl/tx/$txHash');
    final response = await _client.get(uri).timeout(const Duration(seconds: 15));
    final body = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      throw LedgerException(
        statusCode: response.statusCode,
        message: body['error'] as String? ?? 'Could not fetch transaction (${response.statusCode})',
      );
    }

    return LedgerTransactionDetails(
      txHash: body['txHash'] as String,
      blockNumber: body['blockNumber'] as int,
      timestamp: body['timestamp'] != null
          ? DateTime.fromMillisecondsSinceEpoch((body['timestamp'] as int) * 1000)
          : DateTime.now(),
      network: body['network'] as String? ?? 'Ethereum Sepolia',
      confirmations: body['confirmations'] as int? ?? 0,
      isConfirmed: body['isConfirmed'] as bool? ?? false,
    );
  }
}

class LedgerException implements Exception {
  final int statusCode;
  final String message;

  const LedgerException({required this.statusCode, required this.message});

  @override
  String toString() => 'LedgerException($statusCode): $message';
}
