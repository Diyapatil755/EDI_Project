import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import '../models/liveness_challenge.dart';

enum LivenessState {
  idle,
  scanning,
  challenge,
  success,
  failed,
  spoofSuspected,
}

class LivenessDetectionResult {
  final LivenessState state;
  final String message;
  final double progress; // 0.0 to 1.0
  final double confidenceScore;
  final bool isFaceCentered;
  final String? failureReason;

  const LivenessDetectionResult({
    required this.state,
    required this.message,
    this.progress = 0.0,
    this.confidenceScore = 0.0,
    this.isFaceCentered = false,
    this.failureReason,
  });
}

abstract class FaceLivenessService {
  Stream<LivenessDetectionResult> get livenessStream;
  CameraController? get cameraController;
  bool get isCameraInitialized;

  Future<bool> initializeCamera();
  Future<void> startLivenessSession(LivenessChallenge challenge);
  Future<void> cancelLivenessSession();
  void dispose();

  // Simulation controls for testing/demoing all states
  void triggerSimulatedOutcome(LivenessState outcome);
}

/// Steps of the real (ML Kit) liveness state machine.
enum _Phase {
  positioning, // waiting for one large, centred face
  awaitOpen, // blink: eyes must be open first
  awaitClosed, // blink: then both closed
  awaitReopen, // blink: then open again
  awaitTurn, // turn: yaw beyond threshold in the requested direction
  awaitReturn, // turn: back to centre
  awaitSmile,
  done,
}

class CameraMlKitFaceLivenessService implements FaceLivenessService {
  // --- Tuning -------------------------------------------------------------
  static const Duration sessionTimeout = Duration(seconds: 12);

  /// Minimum gap between processed frames (~6-7 fps). Kept fairly high so a
  /// quick blink is not missed between two sampled frames.
  static const Duration _frameInterval = Duration(milliseconds: 150);

  static const double _eyeOpen = 0.7;
  static const double _eyeClosed = 0.3;
  static const double _turnDegrees = 20;
  static const double _centreDegrees = 8;
  static const double _smileThreshold = 0.8;

  /// Face width as a fraction of the (upright) frame width.
  static const double _minFaceWidthPositioning = 0.30;
  static const double _minFaceWidthChallenge = 0.20;

  /// Max offset of the face centre from the frame centre, as a fraction of the
  /// frame size, before / during the challenge.
  static const double _maxCentreOffsetPositioning = 0.18;
  static const double _maxCentreOffsetChallenge = 0.30;

  /// Consecutive good frames needed before the challenge is shown.
  static const int _framesToLock = 3;

  /// Consecutive frames without a usable face tolerated during the challenge
  /// (~1 s) before the attempt fails. Absorbs motion blur during a head turn.
  static const int _maxMissedFramesInChallenge = 6;

  /// ML Kit: positive headEulerAngleY = face turned towards the camera's
  /// right, which for the (unmirrored) front-camera frame is the user's LEFT.
  /// If on-device testing shows left/right swapped, flip this to -1.
  static const int _userLeftYawSign = 1;

  // --- State --------------------------------------------------------------
  final StreamController<LivenessDetectionResult> _controller =
      StreamController<LivenessDetectionResult>.broadcast();

  CameraController? _cameraController;
  CameraDescription? _camera;
  FaceDetector? _faceDetector;
  bool _isInitialized = false;
  Timer? _sessionTimeoutTimer;
  Timer? _mockProgressTimer;
  LivenessState? _simulatedOutcome;

  int _sessionId = 0;
  bool _sessionActive = false;
  bool _isProcessingFrame = false;
  DateTime _lastFrameAt = DateTime.fromMillisecondsSinceEpoch(0);
  LivenessChallenge? _challenge;
  _Phase _phase = _Phase.done;
  int _goodFrames = 0;
  int _missedFrames = 0;
  int _framesSeen = 0;
  int _framesWithValidFace = 0;
  String? _lastMessage;

  @override
  Stream<LivenessDetectionResult> get livenessStream => _controller.stream;

  @override
  CameraController? get cameraController => _cameraController;

  @override
  bool get isCameraInitialized => _isInitialized;

  /// True when real on-device detection can run (camera + ML Kit present).
  bool get _canDetect =>
      !kIsWeb &&
      _cameraController != null &&
      _cameraController!.value.isInitialized &&
      _faceDetector != null;

  @override
  void triggerSimulatedOutcome(LivenessState outcome) {
    _simulatedOutcome = outcome;
  }

  @override
  Future<bool> initializeCamera() async {
    if (kIsWeb) {
      // ML Kit is unavailable on web; sessions use the labelled fallback.
      _isInitialized = true;
      return true;
    }

    try {
      final cameras = await availableCameras();
      CameraDescription? frontCamera;
      for (final camera in cameras) {
        if (camera.lensDirection == CameraLensDirection.front) {
          frontCamera = camera;
          break;
        }
      }
      frontCamera ??= cameras.isNotEmpty ? cameras.first : null;

      if (frontCamera != null) {
        _camera = frontCamera;
        _cameraController = CameraController(
          frontCamera,
          ResolutionPreset.medium,
          enableAudio: false,
          // NV21 is what ML Kit expects on Android; the CameraX plugin packs
          // it into a single plane.
          imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
              ? ImageFormatGroup.nv21
              : ImageFormatGroup.bgra8888,
        );
        await _cameraController!.initialize();
        _faceDetector = FaceDetector(
          options: FaceDetectorOptions(
            enableClassification: true, // eye-open / smile probabilities
            enableTracking: true,
            performanceMode: FaceDetectorMode.fast,
          ),
        );
        _isInitialized = true;
        return true;
      }
    } catch (e) {
      debugPrint('[Liveness] camera init failed: $e');
    }

    // No usable camera: the screen still renders, but a real session will
    // fail rather than pass (see startLivenessSession).
    _isInitialized = true;
    return true;
  }

  @override
  Future<void> startLivenessSession(LivenessChallenge challenge) async {
    await _endSession();
    final sessionId = ++_sessionId;

    // Debug panel: only when the user explicitly picked an outcome.
    if (_simulatedOutcome != null) {
      final targetOutcome = _simulatedOutcome!;
      _simulatedOutcome = null; // one-shot
      _emit(const LivenessDetectionResult(
        state: LivenessState.scanning,
        message: '[SIMULATED] Position your face inside the oval',
        progress: 0.15,
        isFaceCentered: true,
      ));
      _runMockSequence(challenge, targetOutcome, label: '[SIMULATED] ');
      return;
    }

    if (kIsWeb) {
      _emit(const LivenessDetectionResult(
        state: LivenessState.scanning,
        message: '[WEB DEMO] Face detection is not available in the browser',
        progress: 0.15,
      ));
      _runMockSequence(challenge, LivenessState.success,
          label: '[WEB DEMO – NOT VERIFIED] ', successScore: 0.0);
      return;
    }

    if (!_canDetect) {
      _emit(const LivenessDetectionResult(
        state: LivenessState.failed,
        message: 'Camera unavailable',
        failureReason: 'Front camera or face detector could not be started',
      ));
      return;
    }

    _challenge = challenge;
    _phase = _Phase.positioning;
    _goodFrames = 0;
    _missedFrames = 0;
    _framesSeen = 0;
    _framesWithValidFace = 0;
    _lastMessage = null;
    _isProcessingFrame = false;
    _sessionActive = true;

    _emit(const LivenessDetectionResult(
      state: LivenessState.scanning,
      message: 'Position your face inside the oval',
      progress: 0.1,
    ));

    _sessionTimeoutTimer = Timer(sessionTimeout, () {
      if (sessionId != _sessionId || !_sessionActive) return;
      _finish(const LivenessDetectionResult(
        state: LivenessState.failed,
        message: 'Verification challenge failed',
        progress: 0.6,
        failureReason: 'Action not completed within 12s limit',
      ));
    });

    try {
      await _cameraController!.startImageStream(
        (image) => _onFrame(image, sessionId),
      );
    } catch (e) {
      _finish(LivenessDetectionResult(
        state: LivenessState.failed,
        message: 'Camera stream error',
        failureReason: 'Could not start camera stream: $e',
      ));
    }
  }

  // --- Frame pipeline -----------------------------------------------------

  Future<void> _onFrame(CameraImage image, int sessionId) async {
    if (!_sessionActive || sessionId != _sessionId || _isProcessingFrame) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastFrameAt) < _frameInterval) return;
    _lastFrameAt = now;
    _isProcessingFrame = true;

    try {
      final converted = _toInputImage(image);
      if (converted == null) {
        _finish(LivenessDetectionResult(
          state: LivenessState.failed,
          message: 'Unsupported camera format',
          failureReason:
              'Camera delivered ${image.format.group.name} with ${image.planes.length} plane(s); NV21 expected',
        ));
        return;
      }
      final faces = await _faceDetector!.processImage(converted.image);
      if (!_sessionActive || sessionId != _sessionId) return;
      _evaluate(faces, converted.uprightSize);
    } catch (e) {
      debugPrint('[Liveness] frame processing error: $e');
    } finally {
      _isProcessingFrame = false;
    }
  }

  static const Map<DeviceOrientation, int> _orientationDegrees = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  ({InputImage image, Size uprightSize})? _toInputImage(CameraImage image) {
    final camera = _camera!;

    // Rotation needed to bring the sensor frame upright (ML Kit sample logic).
    final deviceDeg =
        _orientationDegrees[_cameraController!.value.deviceOrientation] ?? 0;
    final int rotationDeg;
    if (camera.lensDirection == CameraLensDirection.front) {
      rotationDeg = (camera.sensorOrientation + deviceDeg) % 360;
    } else {
      rotationDeg = (camera.sensorOrientation - deviceDeg + 360) % 360;
    }
    final rotation = InputImageRotationValue.fromRawValue(rotationDeg);
    if (rotation == null) return null;

    if (image.format.group != ImageFormatGroup.nv21 ||
        image.planes.length != 1) {
      return null;
    }
    final plane = image.planes.first;
    final size = Size(image.width.toDouble(), image.height.toDouble());

    final input = InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: size,
        rotation: rotation,
        format: InputImageFormat.nv21,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
    // Face bounding boxes are reported in the upright image's coordinates.
    final swap = rotationDeg == 90 || rotationDeg == 270;
    return (
      image: input,
      uprightSize: swap ? Size(size.height, size.width) : size,
    );
  }

  void _evaluate(List<Face> faces, Size frame) {
    _framesSeen++;
    final inChallenge = _phase != _Phase.positioning;

    if (faces.length > 1) {
      _finish(const LivenessDetectionResult(
        state: LivenessState.failed,
        message: 'Multiple faces detected',
        failureReason: 'More than one face was in view during verification',
      ));
      return;
    }

    final face = faces.isEmpty ? null : faces.first;
    final issue = face == null
        ? 'No face detected – look at the camera'
        : _framingIssue(face, frame, strict: !inChallenge);

    if (issue != null) {
      _goodFrames = 0;
      if (inChallenge) {
        _missedFrames++;
        if (_missedFrames > _maxMissedFramesInChallenge) {
          _finish(LivenessDetectionResult(
            state: LivenessState.failed,
            message: face == null ? 'Face lost' : 'Face moved out of the oval',
            failureReason: face == null
                ? 'No face detected during the challenge'
                : 'Face left the oval during the challenge',
          ));
        }
        return;
      }
      _emitIfChanged(LivenessDetectionResult(
        state: LivenessState.scanning,
        message: issue,
        progress: 0.1,
      ));
      return;
    }

    _missedFrames = 0;
    _framesWithValidFace++;

    if (_phase == _Phase.positioning) {
      _goodFrames++;
      if (_goodFrames < _framesToLock) {
        _emitIfChanged(const LivenessDetectionResult(
          state: LivenessState.scanning,
          message: 'Hold still…',
          progress: 0.25,
          isFaceCentered: true,
        ));
        return;
      }
      _phase = switch (_challenge!.type) {
        ChallengeType.blink => _Phase.awaitOpen,
        ChallengeType.turnLeft || ChallengeType.turnRight => _Phase.awaitTurn,
        ChallengeType.smile => _Phase.awaitSmile,
      };
      _emitChallenge(_challenge!.prompt, 0.4);
    }

    _advanceChallenge(face!);
  }

  /// Returns a user-facing hint if the face is too small / off-centre.
  String? _framingIssue(Face face, Size frame, {required bool strict}) {
    final box = face.boundingBox;
    final widthRatio = box.width / frame.width;
    final dx = (box.center.dx - frame.width / 2).abs() / frame.width;
    final dy = (box.center.dy - frame.height / 2).abs() / frame.height;

    final minWidth =
        strict ? _minFaceWidthPositioning : _minFaceWidthChallenge;
    final maxOffset =
        strict ? _maxCentreOffsetPositioning : _maxCentreOffsetChallenge;

    if (widthRatio < minWidth) return 'Move closer to the camera';
    if (dx > maxOffset || dy > maxOffset) {
      return 'Centre your face inside the oval';
    }
    return null;
  }

  void _advanceChallenge(Face face) {
    switch (_phase) {
      case _Phase.awaitOpen:
      case _Phase.awaitClosed:
      case _Phase.awaitReopen:
        final l = face.leftEyeOpenProbability;
        final r = face.rightEyeOpenProbability;
        if (l == null || r == null) return; // classification unavailable
        final open = l > _eyeOpen && r > _eyeOpen;
        final closed = l < _eyeClosed && r < _eyeClosed;
        if (_phase == _Phase.awaitOpen && open) {
          _phase = _Phase.awaitClosed;
          _emitChallenge('Blink your eyes (slowly)', 0.5);
        } else if (_phase == _Phase.awaitClosed && closed) {
          _phase = _Phase.awaitReopen;
          _emitChallenge('Now open your eyes', 0.75);
        } else if (_phase == _Phase.awaitReopen && open) {
          _succeed();
        }
        break;

      case _Phase.awaitTurn:
      case _Phase.awaitReturn:
        final yaw = face.headEulerAngleY;
        if (yaw == null) return;
        // Positive "towards target" value means turning the requested way.
        final targetSign = _challenge!.type == ChallengeType.turnLeft
            ? _userLeftYawSign
            : -_userLeftYawSign;
        final towardTarget = yaw * targetSign;
        if (_phase == _Phase.awaitTurn) {
          if (towardTarget > _turnDegrees) {
            _phase = _Phase.awaitReturn;
            _emitChallenge('Now look straight at the camera', 0.75);
          } else if (towardTarget < -_turnDegrees) {
            _emitChallenge('Other way – ${_challenge!.prompt.toLowerCase()}', 0.45);
          } else {
            final p = 0.4 + 0.3 * (math.max(0, towardTarget) / _turnDegrees);
            _emitChallenge(_challenge!.prompt, p);
          }
        } else if (yaw.abs() < _centreDegrees) {
          _succeed();
        }
        break;

      case _Phase.awaitSmile:
        final s = face.smilingProbability;
        if (s != null && s > _smileThreshold) _succeed();
        break;

      case _Phase.positioning:
      case _Phase.done:
        break;
    }
  }

  void _succeed() {
    // Share of sampled frames in which a single, well-framed face was seen.
    final score =
        _framesSeen == 0 ? 0.0 : _framesWithValidFace / _framesSeen;
    _finish(LivenessDetectionResult(
      state: LivenessState.success,
      message: 'Liveness verified',
      progress: 1.0,
      confidenceScore: double.parse(score.toStringAsFixed(2)),
      isFaceCentered: true,
    ));
  }

  void _emitChallenge(String message, double progress) {
    _emitIfChanged(LivenessDetectionResult(
      state: LivenessState.challenge,
      message: message,
      progress: progress.clamp(0.0, 1.0),
      isFaceCentered: true,
    ));
  }

  void _emitIfChanged(LivenessDetectionResult r) {
    final key = '${r.state.name}|${r.message}|${(r.progress * 100).round()}';
    if (key == _lastMessage) return;
    _lastMessage = key;
    _emit(r);
  }

  void _emit(LivenessDetectionResult r) {
    if (!_controller.isClosed) _controller.add(r);
  }

  /// Ends the real session with a terminal result and stops the stream.
  void _finish(LivenessDetectionResult result) {
    if (!_sessionActive) return;
    _phase = _Phase.done;
    _emit(result);
    unawaited(_endSession());
  }

  /// Stops timers and the image stream. Safe to call repeatedly.
  Future<void> _endSession() async {
    _sessionActive = false;
    _sessionTimeoutTimer?.cancel();
    _sessionTimeoutTimer = null;
    _mockProgressTimer?.cancel();
    _mockProgressTimer = null;
    final cam = _cameraController;
    if (cam != null && cam.value.isInitialized && cam.value.isStreamingImages) {
      try {
        await cam.stopImageStream();
      } catch (e) {
        debugPrint('[Liveness] stopImageStream failed: $e');
      }
    }
  }

  // --- Simulation / web fallback -----------------------------------------

  void _runMockSequence(
    LivenessChallenge challenge,
    LivenessState targetOutcome, {
    required String label,
    double successScore = 0.96,
  }) {
    int step = 0;
    _mockProgressTimer =
        Timer.periodic(const Duration(milliseconds: 600), (timer) {
      step++;
      if (step == 2) {
        _emit(LivenessDetectionResult(
          state: LivenessState.challenge,
          message: '$label${challenge.prompt}',
          progress: 0.45,
          isFaceCentered: true,
        ));
      } else if (step == 4) {
        _emit(LivenessDetectionResult(
          state: LivenessState.challenge,
          message: '${label}Verifying facial motion...',
          progress: 0.75,
          isFaceCentered: true,
        ));
      } else if (step >= 6) {
        timer.cancel();
        if (targetOutcome == LivenessState.success) {
          _emit(LivenessDetectionResult(
            state: LivenessState.success,
            message: '${label}Liveness verified',
            progress: 1.0,
            confidenceScore: successScore,
            isFaceCentered: true,
          ));
        } else if (targetOutcome == LivenessState.spoofSuspected) {
          _emit(LivenessDetectionResult(
            state: LivenessState.spoofSuspected,
            message: '${label}Screen reflection or photo detected',
            progress: 0.7,
            failureReason:
                'Anti-spoofing algorithm flagged static 2D representation',
          ));
        } else {
          _emit(LivenessDetectionResult(
            state: LivenessState.failed,
            message: '${label}Verification challenge failed',
            progress: 0.6,
            failureReason: 'Action not completed within 12s limit',
          ));
        }
      }
    });
  }

  @override
  Future<void> cancelLivenessSession() async {
    _sessionId++; // invalidate any in-flight frame
    await _endSession();
    _emit(const LivenessDetectionResult(
      state: LivenessState.idle,
      message: 'Ready to mark attendance',
    ));
  }

  @override
  void dispose() {
    _sessionId++;
    _sessionActive = false;
    _sessionTimeoutTimer?.cancel();
    _mockProgressTimer?.cancel();
    _cameraController?.dispose();
    _faceDetector?.close();
    _controller.close();
  }
}
