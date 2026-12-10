import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import '../core/constants/app_constants.dart';
import '../models/attendance_record.dart';
import '../models/evidence_model.dart';
import 'geofence_config_service.dart';
import 'ledger_service.dart';

abstract class AttendanceRepository {
  Future<ServerVerificationResult> submitAttendanceEvidence(
    AttendanceEvidence evidence,
  );
  Future<AttendanceRecord?> getTodayRecord();
  Future<List<AttendanceRecord>> getAttendanceHistory();
  Future<int> syncOfflinePendingRecords();
  Stream<AttendanceRecord?> get todayRecordStream;

  /// Fires whenever saved attendance changes (new mark, offline sync, or a
  /// different user signing in), so lists can reload.
  Stream<void> get recordsChanged;
}

/// A mark that passed verification but has not reached Firestore yet
/// (taken while offline, or the Firestore write failed transiently).
class _PendingMark {
  final String uid;
  final String dayKey;
  final bool isCheckOut;
  final DateTime time;
  final DateTime? checkInTime; // for check-outs
  final AttendanceEvidence evidence;
  String? ledgerHash; // set once anchored, so a retry never re-anchors

  _PendingMark({
    required this.uid,
    required this.dayKey,
    required this.isCheckOut,
    required this.time,
    required this.evidence,
    this.checkInTime,
  });
}

/// Attendance repository backed by Firestore:
///   attendance/{uid}/records/{yyyy-MM-dd}
///
/// One document per day. Check-in creates it; check-out sets `checkOut`
/// (once — enforced by the security rules as well).
class FirebaseAttendanceRepository implements AttendanceRepository {
  static const String collection = 'attendance';
  static const String recordsSubcollection = 'records';

  /// Firestore status values.
  static const String statusOnTime = 'on_time';
  static const String statusLate = 'late';
  static const String statusHalfDay = 'half_day';

  /// Check-in after 09:45 (shift 09:30 + 15 min grace) is late.
  static const int lateAfterHour = 9;
  static const int lateAfterMinute = 45;

  /// Worked less than this (7.5 h) at check-out -> half day.
  static const int fullDayMinutes = 450;

  /// How long to wait for the server to acknowledge a write. After this the
  /// write stays in Firestore's local (persisted) queue and is sent later.
  static const Duration _writeAckTimeout = Duration(seconds: 10);

  static final DateFormat _dayFormat = DateFormat('yyyy-MM-dd');

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final LedgerService _ledgerService;
  final GeofenceConfigService _geofenceConfig;
  final StreamController<AttendanceRecord?> _todayStreamController =
      StreamController<AttendanceRecord?>.broadcast();
  final StreamController<void> _changesController =
      StreamController<void>.broadcast();

  final List<_PendingMark> _offlineQueue = [];
  AttendanceRecord? _todayRecord;
  String? _uid;
  bool _isSyncing = false;
  StreamSubscription<User?>? _authSub;

  FirebaseAttendanceRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    LedgerService? ledgerService,
    required GeofenceConfigService geofenceConfig,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance,
        _ledgerService = ledgerService ?? MockLedgerService(),
        _geofenceConfig = geofenceConfig {
    _initPersistence();
    _uid = _auth.currentUser?.uid;
    _authSub = _auth.authStateChanges().listen(_onAuthChanged);
  }

  void _initPersistence() {
    try {
      _firestore.settings = const Settings(
        persistenceEnabled: true,
        cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
      );
    } catch (_) {
      // Persistence already configured
    }
  }

  Future<void> _onAuthChanged(User? user) async {
    if (user?.uid == _uid) return;
    _uid = user?.uid;
    _todayRecord = null;
    _todayStreamController.add(null);
    _changesController.add(null);
    if (_uid != null) await getTodayRecord();
  }

  // ---------------------------------------------------------------- helpers

  static String _dayKey(DateTime t) => _dayFormat.format(t);

  static bool _isLate(DateTime checkIn) =>
      checkIn.hour > lateAfterHour ||
      (checkIn.hour == lateAfterHour && checkIn.minute > lateAfterMinute);

  static String _checkInStatus(DateTime checkIn) =>
      _isLate(checkIn) ? statusLate : statusOnTime;

  static String _checkOutStatus(DateTime checkIn, DateTime checkOut) =>
      checkOut.difference(checkIn).inMinutes < fullDayMinutes
          ? statusHalfDay
          : _checkInStatus(checkIn);

  CollectionReference<Map<String, dynamic>> _records(String uid) => _firestore
      .collection(collection)
      .doc(uid)
      .collection(recordsSubcollection);

  /// Today's record, only if it really is today's (app open past midnight).
  AttendanceRecord? get _currentToday {
    final r = _todayRecord;
    if (r == null || r.id != _dayKey(DateTime.now())) return null;
    return r;
  }

  void _setToday(AttendanceRecord? record) {
    _todayRecord = record;
    _todayStreamController.add(record);
  }

  static AttendanceRecord _fromSnapshot(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final d = doc.data() ?? const <String, dynamic>{};
    final checkIn = (d['checkIn'] as Timestamp?)?.toDate();
    final checkOut = (d['checkOut'] as Timestamp?)?.toDate();
    final date = DateTime.tryParse(d['date'] as String? ?? doc.id) ??
        checkIn ??
        DateTime.now();

    final AttendanceStatus status;
    switch (d['status']) {
      case statusLate:
        status = AttendanceStatus.late;
        break;
      case statusHalfDay:
        status = AttendanceStatus.halfDay;
        break;
      default:
        status = checkOut == null
            ? AttendanceStatus.checkedIn
            : AttendanceStatus.onTime;
    }

    final workedFromTimes = (checkIn != null && checkOut != null)
        ? checkOut.difference(checkIn).inMinutes
        : 0;

    return AttendanceRecord(
      id: doc.id,
      date: date,
      checkInTime: checkIn,
      checkOutTime: checkOut,
      status: status,
      totalWorkMinutes:
          (d['totalWorkMinutes'] as num?)?.toInt() ?? workedFromTimes,
      ledgerHash: (d['checkOutTxHash'] ?? d['txHash']) as String?,
      isOfflineQueued: false,
      isSynced: !doc.metadata.hasPendingWrites,
    );
  }

  Map<String, dynamic> _checkInData(
    String dayKey,
    DateTime time,
    AttendanceEvidence ev,
    String? txHash, {
    required bool markedOffline,
  }) =>
      {
        'date': dayKey,
        'checkIn': Timestamp.fromDate(time),
        'checkOut': null,
        'status': _checkInStatus(time),
        'txHash': txHash,
        'distanceMeters': ev.distanceToOfficeMeters,
        'deviceId': ev.deviceId,
        'markedOffline': markedOffline,
        'createdAt': FieldValue.serverTimestamp(),
      };

  Map<String, dynamic> _checkOutData(
    DateTime checkIn,
    DateTime time,
    AttendanceEvidence ev,
    String? txHash, {
    required bool markedOffline,
  }) =>
      {
        'checkOut': Timestamp.fromDate(time),
        'status': _checkOutStatus(checkIn, time),
        'totalWorkMinutes': time.difference(checkIn).inMinutes,
        'checkOutTxHash': txHash,
        'checkOutDistanceMeters': ev.distanceToOfficeMeters,
        'checkOutDeviceId': ev.deviceId,
        'checkOutMarkedOffline': markedOffline,
        'checkedOutAt': FieldValue.serverTimestamp(),
      };

  /// Writes a mark to Firestore. Returns true once the server acknowledged
  /// it, false if it is still waiting in Firestore's local write queue.
  /// Throws [FirebaseException] if the server rejected it.
  Future<bool> _writeMark(_PendingMark m) async {
    final ref = _records(m.uid).doc(m.dayKey);
    final write = m.isCheckOut
        ? ref.update(_checkOutData(
            m.checkInTime ?? m.time,
            m.time,
            m.evidence,
            m.ledgerHash,
            markedOffline: m.evidence.isOfflineQueued,
          ))
        : ref.set(_checkInData(
            m.dayKey,
            m.time,
            m.evidence,
            m.ledgerHash,
            markedOffline: m.evidence.isOfflineQueued,
          ));
    try {
      await write.timeout(_writeAckTimeout);
      return true;
    } on TimeoutException {
      // Already applied to the local cache; Firestore will deliver it.
      return false;
    }
  }

  /// Local view of a mark (before / without a Firestore round-trip).
  AttendanceRecord _localRecordFor(
    _PendingMark m, {
    required bool queued,
    required bool synced,
  }) {
    if (m.isCheckOut) {
      final checkIn = m.checkInTime ?? m.time;
      final status = _checkOutStatus(checkIn, m.time);
      return (_currentToday ??
              AttendanceRecord(id: m.dayKey, date: checkIn, checkInTime: checkIn))
          .copyWith(
        checkOutTime: m.time,
        totalWorkMinutes: m.time.difference(checkIn).inMinutes,
        status: status == statusHalfDay
            ? AttendanceStatus.halfDay
            : status == statusLate
                ? AttendanceStatus.late
                : AttendanceStatus.onTime,
        ledgerHash: m.ledgerHash,
        isOfflineQueued: queued,
        isSynced: synced,
      );
    }
    return AttendanceRecord(
      id: m.dayKey,
      date: m.time,
      checkInTime: m.time,
      status: _isLate(m.time)
          ? AttendanceStatus.late
          : AttendanceStatus.checkedIn,
      ledgerHash: m.ledgerHash,
      isOfflineQueued: queued,
      isSynced: synced,
    );
  }

  // ------------------------------------------------------------------ reads

  @override
  Stream<AttendanceRecord?> get todayRecordStream =>
      _todayStreamController.stream;

  @override
  Stream<void> get recordsChanged => _changesController.stream;

  @override
  Future<AttendanceRecord?> getTodayRecord() async {
    final uid = _uid;
    if (uid == null) return null;

    // A mark that hasn't reached Firestore yet wins over what's stored.
    final local = _currentToday;
    if (local != null && local.isOfflineQueued) return local;

    try {
      final doc = await _records(uid).doc(_dayKey(DateTime.now())).get();
      if (uid != _uid) return null; // signed out meanwhile
      _setToday(doc.exists ? _fromSnapshot(doc) : null);
    } on FirebaseException catch (_) {
      // Offline with nothing cached: keep whatever we already had.
    }
    return _currentToday;
  }

  @override
  Future<List<AttendanceRecord>> getAttendanceHistory() async {
    final uid = _uid;
    if (uid == null) return const [];

    final snap = await _records(uid)
        .orderBy('checkIn', descending: true)
        .limit(120)
        .get();
    final list = snap.docs.map(_fromSnapshot).toList();

    // Overlay today's not-yet-synced mark.
    final local = _currentToday;
    if (local != null && local.isOfflineQueued) {
      list.removeWhere((r) => r.id == local.id);
      list.insert(0, local);
    }
    return List.unmodifiable(list);
  }

  // ----------------------------------------------------------------- writes

  @override
  Future<ServerVerificationResult> submitAttendanceEvidence(
    AttendanceEvidence evidence,
  ) async {
    // Zero-trust server evaluation simulation:
    // 1. Validate Firebase Auth Token
    final uid = _uid;
    if (uid == null ||
        evidence.idToken.isEmpty ||
        evidence.idToken.contains('expired')) {
      return const ServerVerificationResult(
        isSuccess: false,
        status: ServerDecisionStatus.tokenExpired,
        message: AppConstants.msgSessionExpired,
      );
    }

    // 2. Validate Mock Location
    if (evidence.isMockLocation) {
      return const ServerVerificationResult(
        isSuccess: false,
        status: ServerDecisionStatus.mockLocationDetected,
        message: AppConstants.msgMockLocation,
      );
    }

    // 3. Validate Geofence (radius set by the admin in Firestore)
    final fence = await _geofenceConfig.refresh();
    if (evidence.distanceToOfficeMeters > fence.radiusMeters) {
      return ServerVerificationResult(
        isSuccess: false,
        status: ServerDecisionStatus.outsideGeofence,
        message:
            'Outside office perimeter. You are ${evidence.distanceToOfficeMeters.toStringAsFixed(0)} m from office (limit: ${fence.radiusMeters.toStringAsFixed(0)} m).',
      );
    }

    // 4. Validate Registered Device ID
    if (evidence.deviceId.contains('ROGUE') || evidence.deviceId.contains('UNREGISTERED')) {
      return const ServerVerificationResult(
        isSuccess: false,
        status: ServerDecisionStatus.unregisteredDevice,
        message: AppConstants.msgUnregisteredDevice,
      );
    }

    // 5. Validate Liveness result
    if (!evidence.livenessPassedClaim || evidence.livenessScore < 0.8) {
      return const ServerVerificationResult(
        isSuccess: false,
        status: ServerDecisionStatus.livenessFailed,
        message: AppConstants.msgLivenessFailed,
      );
    }

    // Work out whether this is a check-in or a check-out for today.
    final now = DateTime.now();
    final dayKey = _dayKey(now);
    if (_currentToday == null && !evidence.isOfflineQueued) {
      await getTodayRecord();
    }
    final today = _currentToday;
    if (today?.checkOutTime != null) {
      return const ServerVerificationResult(
        isSuccess: false,
        status: ServerDecisionStatus.verified,
        message: 'You have already checked in and out today.',
      );
    }
    final isCheckOut = today?.checkInTime != null;

    final mark = _PendingMark(
      uid: uid,
      dayKey: dayKey,
      isCheckOut: isCheckOut,
      time: now,
      checkInTime: today?.checkInTime,
      evidence: evidence,
    );

    // 6. Offline: keep the mark locally; it is anchored and written to
    // Firestore by syncOfflinePendingRecords() once back online.
    if (evidence.isOfflineQueued) {
      _offlineQueue.add(mark);
      _setToday(_localRecordFor(mark, queued: true, synced: false));
      _changesController.add(null);
      return const ServerVerificationResult(
        isSuccess: true,
        status: ServerDecisionStatus.verified,
        message: 'Attendance saved locally. Will sync when back online.',
      );
    }

    // 7. Legitimate Verified Check-in or Check-out
    //
    // The ledger only ever receives the caller's Firebase ID token — never
    // a client-asserted uid or employee id. The relay (or, in mock mode,
    // nothing real at all) is the only place identity is derived from it.
    try {
      mark.ledgerHash = await _ledgerService.anchorAttendance(
        idToken: evidence.idToken,
        timestamp: now,
        type: isCheckOut ? 'CHECK_OUT' : 'CHECK_IN',
      );
    } on LedgerException catch (e) {
      // A same-day double check-in/out hits the contract's once-per-day
      // guard (HTTP 409 / "AlreadyRecorded") — surface that distinctly
      // instead of a generic failure.
      return ServerVerificationResult(
        isSuccess: false,
        status: ServerDecisionStatus.verified,
        message: e.statusCode == 409
            ? 'Already anchored on-chain for today.'
            : 'Verified, but could not anchor to the ledger: ${e.message}',
      );
    }

    // 8. Persist to Firestore.
    var queued = false;
    var acked = false;
    try {
      acked = await _writeMark(mark);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        return ServerVerificationResult(
          isSuccess: false,
          status: ServerDecisionStatus.verified,
          message:
              'Anchored to the ledger, but the attendance database refused the save (permission denied).',
          ledgerHash: mark.ledgerHash,
        );
      }
      // Transient failure: keep it (with its ledger hash) and retry on sync.
      _offlineQueue.add(mark);
      queued = true;
    }

    _setToday(_localRecordFor(mark, queued: queued, synced: acked));
    _changesController.add(null);

    final what = isCheckOut ? 'Check-out' : 'Check-in';
    return ServerVerificationResult(
      isSuccess: true,
      status: ServerDecisionStatus.verified,
      message: queued
          ? '$what anchored to ledger. Saving will retry when back online.'
          : '$what verified and anchored to ledger.',
      ledgerHash: mark.ledgerHash,
      serverTimestamp: now,
    );
  }

  @override
  Future<int> syncOfflinePendingRecords() async {
    if (_isSyncing || _offlineQueue.isEmpty) return 0;
    _isSyncing = true;
    var synced = 0;
    try {
      // In order: a queued check-out needs its check-in written first.
      while (_offlineQueue.isNotEmpty) {
        final m = _offlineQueue.first;
        if (m.uid != _uid) {
          // Marked by a user who is no longer signed in; leave it for them.
          break;
        }

        if (m.ledgerHash == null) {
          try {
            // Anchor using the idToken from the evidence that was actually
            // queued, not a different (possibly now-expired) one.
            m.ledgerHash = await _ledgerService.anchorAttendance(
              idToken: m.evidence.idToken,
              timestamp: m.time,
              type: m.isCheckOut ? 'CHECK_OUT' : 'CHECK_IN',
            );
          } on LedgerException catch (e) {
            if (e.statusCode != 409) break; // retry on the next sync
            // 409: already anchored for today — still save the record.
          }
        }

        try {
          await _writeMark(m);
        } on FirebaseException catch (e) {
          if (e.code == 'permission-denied') {
            _offlineQueue.removeAt(0); // will never succeed; don't loop
            continue;
          }
          break; // transient; retry on the next sync
        }

        _offlineQueue.removeAt(0);
        synced++;
      }
    } finally {
      _isSyncing = false;
    }

    if (synced > 0) {
      final pendingToday =
          _offlineQueue.any((m) => m.dayKey == _currentToday?.id);
      if (!pendingToday && _currentToday != null) {
        _setToday(_currentToday!.copyWith(isOfflineQueued: false));
      }
      await getTodayRecord();
      _changesController.add(null);
    }
    return synced;
  }

  void dispose() {
    _authSub?.cancel();
    _todayStreamController.close();
    _changesController.close();
  }
}
