import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/conversion_job.dart';
import '../models/media_asset.dart';
import 'conversion_engine.dart';
import 'conversion_planner.dart';
import 'database_service.dart';
import 'desktop_media_engine.dart';
import 'media_metadata_service.dart';
import 'media_repository.dart';
import 'media_storage_bridge.dart';
import 'native_bridge_ffi.dart';
import 'notification_service.dart';
import 'output_manager.dart';
import 'storage_service.dart';

class JobQueueService extends ChangeNotifier {
  static const String _keyMaxConcurrency = 'v2a_max_concurrency';
  static const MethodChannel _serviceChannel =
      MethodChannel('com.v2a.converter/foreground_service');

  static final JobQueueService _instance = JobQueueService._internal();
  factory JobQueueService() => _instance;
  JobQueueService._internal() {
    _setupNativeServiceCallbacks();
  }

  final DatabaseService _db = DatabaseService();
  final ConversionEngine _engine = ConversionEngine();
  final NotificationService _notifications = NotificationService();

  List<ConversionJob> _jobs = [];
  List<ConversionJob> get jobs => List.unmodifiable(_jobs);

  int _maxConcurrency = 1;
  int get maxConcurrency => _maxConcurrency;
  int _nativeSchedulerHandle = 0;
  ResourcePolicyResult? _lastPolicy;
  ResourcePolicyResult? get lastPolicy => _lastPolicy;
  bool _isQueuePaused = false;
  bool get isQueuePaused => _isQueuePaused;
  bool _isInitialized = false;

  final Set<String> _runningJobIds = {};
  final Set<String> _cancelledQueueJobIds = {};

  bool get isProcessing => _runningJobIds.isNotEmpty;

  ConversionJob? _activeJob;
  ConversionJob? get activeJob => _activeJob;

  int get totalJobsCount => _jobs.length;
  int get activeJobCount =>
      _jobs.where((j) => j.status.isActive).length;
  int get runningStageCount =>
      _jobs.where((j) => j.status.isRunningStage).length;
  int get queuedJobCount =>
      _jobs.where((j) => j.status == JobStatus.queued).length;
  int get pausedJobCount =>
      _jobs.where((j) => j.status == JobStatus.paused).length;
  int get completedJobCount =>
      _jobs.where((j) => j.status == JobStatus.completed).length;
  int get failedJobCount => _jobs
      .where((j) =>
          j.status == JobStatus.failed || j.status == JobStatus.interrupted)
      .length;
  int get cancelledJobCount =>
      _jobs.where((j) => j.status == JobStatus.cancelled).length;

  /// Overall batch progress between 0.0 and 1.0
  double get batchProgress {
    if (_jobs.isEmpty) return 0.0;
    double totalWeight = 0.0;
    for (final job in _jobs) {
      if (job.status == JobStatus.completed) {
        totalWeight += 1.0;
      } else if (job.status.isRunningStage) {
        totalWeight += job.progress.clamp(0.0, 1.0);
      }
    }
    return (totalWeight / _jobs.length).clamp(0.0, 1.0);
  }

  void _setupNativeServiceCallbacks() {
    if (kIsWeb) return;
    try {
      _serviceChannel.setMethodCallHandler((call) async {
        if (call.method == 'onCancelAllRequested') {
          await cancelAllJobs();
        }
      });
    } catch (_) {}
  }

  Future<void> init() async {
    if (!_isInitialized) {
      await _notifications.init();
      await _loadRecommendedConcurrency();
      _isInitialized = true;
    }
    await _db.recoverInterruptedJobs();
    await reloadJobs();
    _cleanupStaleTempFilesInBackground();
    _processNextInQueue();
  }

  Future<void> _loadRecommendedConcurrency() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_keyMaxConcurrency);
      final profileIdx = prefs.getInt('v2a_resource_profile') ?? 0;
      final requestedProfile = profileIdx == 0 ? -1 : (profileIdx - 1);
      final snap = await StorageService().getDeviceResourceSnapshot();
      final totalMb = snap.totalRamBytes ~/ (1024 * 1024);
      final availMb = snap.availableRamBytes ~/ (1024 * 1024);
      final thermalCode = switch (snap.thermalStatus.toLowerCase()) {
        'light' => 1,
        'moderate' => 2,
        'severe' || 'critical' => 3,
        _ => 0,
      };
      final policy = NativeBridgeFfi().computeResourcePolicy(
        totalRamMb: totalMb > 0 ? totalMb : 4096,
        availRamMb: availMb > 0 ? availMb : 2048,
        thermalCode: thermalCode,
        requestedProfile: requestedProfile,
      );
      _lastPolicy = policy;
      if (_nativeSchedulerHandle == 0) {
        _nativeSchedulerHandle = NativeBridgeFfi().createScheduler(
          maxConcurrency: policy.maxConcurrency,
          profileCode: policy.profileCode,
        );
      }
      if (saved != null) {
        _maxConcurrency = saved.clamp(1, 4);
        return;
      }
      _maxConcurrency = policy.maxConcurrency;
      return;
    } catch (_) {}

    final cores = Platform.numberOfProcessors;
    if (Platform.isAndroid) {
      _maxConcurrency = cores >= 8 ? 2 : 1;
    } else {
      _maxConcurrency = cores >= 8 ? 3 : (cores >= 4 ? 2 : 1);
    }
  }

  Future<void> setMaxConcurrency(int value) async {
    final clamped = value.clamp(1, 4);
    _maxConcurrency = clamped;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_keyMaxConcurrency, clamped);
    } catch (_) {}
    notifyListeners();
    _processNextInQueue();
  }

  Future<void> _cleanupStaleTempFilesInBackground() async {
    try {
      final dir = await OutputManager().getActiveOutputDirectory();
      await OutputManager().cleanupAbandonedTempFiles(dir.path);
    } catch (_) {}
  }

  Future<void> reloadJobs() async {
    _jobs = await _db.getAllJobs();
    notifyListeners();
  }

  Future<void> enqueueJob(ConversionJob job) async {
    _cancelledQueueJobIds.remove(job.id);
    _engine.clearCancellationFlag(job.id);
    _jobs.insert(0, job);
    try {
      await _db.insertJob(job);
    } catch (e) {
      debugPrint('[JobQueueService] DB insert warning: $e');
    }
    notifyListeners();
    _processNextInQueue();
  }

  Future<void> enqueueBatch(List<ConversionJob> batchJobs) async {
    for (final job in batchJobs) {
      _cancelledQueueJobIds.remove(job.id);
      _engine.clearCancellationFlag(job.id);
      _jobs.add(job);
      try {
        await _db.insertJob(job);
      } catch (e) {
        debugPrint('[JobQueueService] DB insert warning: $e');
      }
    }
    notifyListeners();
    _processNextInQueue();
  }

  Future<void> pauseQueue() async {
    _isQueuePaused = true;
    for (int i = 0; i < _jobs.length; i++) {
      if (_jobs[i].status == JobStatus.queued) {
        _jobs[i] = _jobs[i].copyWith(status: JobStatus.paused);
        try {
          await _db.updateJob(_jobs[i]);
        } catch (_) {}
      }
    }
    notifyListeners();
  }

  Future<void> resumeQueue() async {
    _isQueuePaused = false;
    for (int i = 0; i < _jobs.length; i++) {
      if (_jobs[i].status == JobStatus.paused) {
        if (_runningJobIds.contains(_jobs[i].id) &&
            !Platform.isAndroid &&
            !Platform.isIOS) {
          DesktopMediaEngine().resumeActiveProcess(_jobs[i].id);
          _jobs[i] = _jobs[i].copyWith(status: JobStatus.running);
        } else {
          _jobs[i] = _jobs[i].copyWith(status: JobStatus.queued);
        }
        try {
          await _db.updateJob(_jobs[i]);
        } catch (_) {}
      }
    }
    notifyListeners();
    _processNextInQueue();
  }

  Future<bool> pauseJob(String jobId) async {
    final index = _jobs.indexWhere((j) => j.id == jobId);
    if (index == -1) return false;
    final job = _jobs[index];

    if (job.status == JobStatus.queued) {
      _jobs[index] = job.copyWith(status: JobStatus.paused);
      try {
        await _db.updateJob(_jobs[index]);
      } catch (_) {}
      notifyListeners();
      return true;
    }

    if (job.status == JobStatus.running &&
        !Platform.isAndroid &&
        !Platform.isIOS &&
        !Platform.isWindows) {
      final ok = DesktopMediaEngine().pauseActiveProcess(jobId);
      if (ok) {
        _jobs[index] = job.copyWith(status: JobStatus.paused);
        try {
          await _db.updateJob(_jobs[index]);
        } catch (_) {}
        notifyListeners();
        return true;
      }
    }
    return false;
  }

  Future<void> resumeJob(String jobId) async {
    final index = _jobs.indexWhere((j) => j.id == jobId);
    if (index == -1) return;
    final job = _jobs[index];
    if (job.status != JobStatus.paused) return;

    if (_runningJobIds.contains(jobId) && !Platform.isAndroid && !Platform.isIOS) {
      DesktopMediaEngine().resumeActiveProcess(jobId);
      _jobs[index] = job.copyWith(status: JobStatus.running);
      try {
        await _db.updateJob(_jobs[index]);
      } catch (_) {}
      notifyListeners();
      return;
    }

    _jobs[index] = job.copyWith(status: JobStatus.queued);
    try {
      await _db.updateJob(_jobs[index]);
    } catch (_) {}
    notifyListeners();
    _processNextInQueue();
  }

  Future<void> cancelJob(String jobId) async {
    final index = _jobs.indexWhere((j) => j.id == jobId);
    if (index == -1) return;

    final job = _jobs[index];
    _cancelledQueueJobIds.add(jobId);

    if (job.status.isRunningStage) {
      _jobs[index] = job.copyWith(status: JobStatus.cancelling);
      notifyListeners();
      await _engine.cancelJob(jobId);
    } else if (job.status == JobStatus.queued || job.status == JobStatus.paused) {
      _jobs[index] = job.copyWith(
        status: JobStatus.cancelled,
        errorMessage: 'Cancelled by user',
        completedAt: DateTime.now(),
      );
      try {
        await _db.updateJob(_jobs[index]);
      } catch (_) {}
      notifyListeners();
    }
  }

  Future<void> cancelAllJobs() async {
    final activeIds = _jobs
        .where((j) => j.status.isActive || j.status == JobStatus.paused)
        .map((j) => j.id)
        .toList();
    for (final id in activeIds) {
      await cancelJob(id);
    }
  }

  Future<void> retryJob(String jobId) async {
    final index = _jobs.indexWhere((j) => j.id == jobId);
    if (index == -1) return;

    _cancelledQueueJobIds.remove(jobId);
    _engine.clearCancellationFlag(jobId);

    final job = _jobs[index];
    _jobs[index] = job.copyWith(
      status: JobStatus.queued,
      progress: 0.0,
      speedRatio: 0.0,
      currentTimeMs: 0,
      elapsedSeconds: 0,
      estimatedRemainingSeconds: 0,
      clearErrorMessage: true,
      clearDiagnosticLog: true,
      clearCompletedAt: true,
    );
    try {
      await _db.updateJob(_jobs[index]);
    } catch (_) {}
    notifyListeners();
    _processNextInQueue();
  }

  Future<void> retryAllFailed() async {
    final failedIds = _jobs
        .where((j) =>
            j.status == JobStatus.failed || j.status == JobStatus.interrupted)
        .map((j) => j.id)
        .toList();
    for (final id in failedIds) {
      await retryJob(id);
    }
  }

  Future<void> removeJob(String jobId) async {
    if (_runningJobIds.contains(jobId)) {
      await cancelJob(jobId);
    }
    _jobs.removeWhere((j) => j.id == jobId);
    try {
      await _db.deleteJob(jobId);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> removeJobsBulk(Iterable<String> jobIds) async {
    final ids = jobIds.toSet();
    for (final id in ids) {
      if (_runningJobIds.contains(id)) {
        await cancelJob(id);
      }
    }
    _jobs.removeWhere((j) => ids.contains(j.id));
    for (final id in ids) {
      try {
        await _db.deleteJob(id);
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> clearCompleted() async {
    _jobs.removeWhere((j) => j.status == JobStatus.completed);
    try {
      await _db.clearCompletedHistory();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _processNextInQueue() async {
    if (_isQueuePaused) return;

    // Thermal throttling safety check on Android
    int effectiveConcurrency = _maxConcurrency;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final profileIdx = prefs.getInt('v2a_resource_profile') ?? 0;
        final requestedProfile = profileIdx == 0 ? -1 : (profileIdx - 1);
        final snap = await StorageService().getDeviceResourceSnapshot();
        final totalMb = snap.totalRamBytes ~/ (1024 * 1024);
        final availMb = snap.availableRamBytes ~/ (1024 * 1024);
        final thermalCode = switch (snap.thermalStatus.toLowerCase()) {
          'light' => 1,
          'moderate' => 2,
          'severe' || 'critical' => 3,
          _ => 0,
        };
        final policy = NativeBridgeFfi().computeResourcePolicy(
          totalRamMb: totalMb > 0 ? totalMb : 4096,
          availRamMb: availMb > 0 ? availMb : 2048,
          thermalCode: thermalCode,
          requestedProfile: requestedProfile,
        );
        _lastPolicy = policy;
        if (effectiveConcurrency > policy.maxConcurrency) {
          effectiveConcurrency = policy.maxConcurrency;
        }
        if (_nativeSchedulerHandle != 0) {
          NativeBridgeFfi().setSchedulerLimits(
            _nativeSchedulerHandle,
            maxConcurrency: effectiveConcurrency,
            profileCode: policy.profileCode,
            thermalLevel: thermalCode,
          );
        }
      } catch (_) {}
    }

    while (_runningJobIds.length < effectiveConcurrency && !_isQueuePaused) {
      final nextIndex = _jobs.indexWhere(
        (j) =>
            j.status == JobStatus.queued &&
            !_runningJobIds.contains(j.id) &&
            !_cancelledQueueJobIds.contains(j.id),
      );
      if (nextIndex == -1) break;

      final jobToRun = _jobs[nextIndex];
      if (_nativeSchedulerHandle != 0) {
        NativeBridgeFfi().enqueueSchedulerJob(
          _nativeSchedulerHandle,
          jobToRun.id,
          1,
          jobToRun.sourceSizeBytes,
        );
        NativeBridgeFfi().markSchedulerJobState(
          _nativeSchedulerHandle,
          jobToRun.id,
          1,
        );
      }
      _runningJobIds.add(jobToRun.id);
      _updateAndroidForegroundService();
      unawaited(_executeSingleJob(jobToRun.id));
    }
  }

  Future<void> _updateJobStage(
    String jobId,
    ConversionJob Function(ConversionJob) transform,
  ) async {
    final idx = _jobs.indexWhere((j) => j.id == jobId);
    if (idx == -1) return;
    _jobs[idx] = transform(_jobs[idx]);
    _activeJob = _jobs[idx];
    notifyListeners();
    try {
      await _db.updateJob(_jobs[idx]);
    } catch (_) {}
  }

  Future<void> _executeSingleJob(String jobId) async {
    try {
      // Stage 1: VALIDATING
      if (_cancelledQueueJobIds.contains(jobId)) {
        await _markCancelled(jobId);
        return;
      }
      await _updateJobStage(jobId, (j) => j.copyWith(status: JobStatus.validating));

      var job = _jobs.where((j) => j.id == jobId).firstOrNull;
      if (job == null) return;

      if (job.sourcePath.startsWith('content://')) {
        final avail = await MediaStorageBridge().checkUriAvailability(job.sourcePath);
        if (avail != MediaAvailability.available) {
          await _markFailed(
            jobId,
            avail == MediaAvailability.permissionRevoked
                ? 'Source document access was revoked: ${job.sourceFileName}'
                : 'Source media URI is missing or unavailable: ${job.sourceFileName}',
          );
          return;
        }
      } else {
        final srcFile = File(job.sourcePath);
        if (!await srcFile.exists() || await srcFile.length() == 0) {
          await _markFailed(
            jobId,
            'Source file is missing or unreadable: ${job.sourcePath}',
          );
          return;
        }
      }

      // Stage 2: INSPECTING
      if (_cancelledQueueJobIds.contains(jobId)) {
        await _markCancelled(jobId);
        return;
      }
      await _updateJobStage(jobId, (j) => j.copyWith(status: JobStatus.inspecting));

      job = _jobs.where((j) => j.id == jobId).firstOrNull;
      if (job == null) return;

      // Probe source file when duration/codec/channels are missing or need verification
      if (job.sourceDurationMs <= 0 || job.selectedAudioCodec.isEmpty) {
        final inspected =
            await MediaMetadataService().analyzeMediaFile(job.sourcePath);
        if (inspected.isCorrupted) {
          await _markFailed(
            jobId,
            inspected.validationError ?? 'Media file failed FFprobe inspection',
          );
          return;
        }
        if (inspected.audioTracks.isEmpty) {
          await _markFailed(
            jobId,
            'No audio streams detected inside ${job.sourceFileName}',
          );
          return;
        }
        final track = inspected.trackBySelection(
          audioStreamIndex: job.audioStreamIndex,
          containerIndex: job.selectedAudioTrackIndex,
        );
        await _updateJobStage(
          jobId,
          (j) => j.copyWith(
            sourceSizeBytes: inspected.sizeBytes,
            sourceDurationMs: inspected.duration.inMilliseconds,
            selectedAudioCodec: track?.codec ?? j.selectedAudioCodec,
            sourceChannels: track?.channels ?? j.sourceChannels,
            sourceSampleRateHz: track?.sampleRate ?? j.sourceSampleRateHz,
            selectedAudioTrackIndex: track?.index ?? j.selectedAudioTrackIndex,
            audioStreamIndex: track?.audioStreamIndex ?? j.audioStreamIndex,
          ),
        );
      }

      // Stage 3: PREPARING
      if (_cancelledQueueJobIds.contains(jobId)) {
        await _markCancelled(jobId);
        return;
      }
      job = _jobs.where((j) => j.id == jobId).firstOrNull;
      if (job == null) return;

      final plan = SmartConversionPlanner.plan(job);
      await _updateJobStage(
        jobId,
        (j) => j.copyWith(
          status: JobStatus.preparing,
          processingMethod: plan.method.label,
        ),
      );

      if (_cancelledQueueJobIds.contains(jobId)) {
        await _markCancelled(jobId);
        return;
      }

      // Stage 4: RUNNING
      await _updateJobStage(jobId, (j) => j.copyWith(status: JobStatus.running));
      job = _jobs.where((j) => j.id == jobId).firstOrNull;
      if (job == null) return;

      final notifId = job.id.hashCode.abs() % 100000;
      int lastNotifPercent = -1;

      final result = await _engine.executeConversion(
        job: job,
        onFinalizingStage: () async {
          // Stage 5: FINALIZING
          await _updateJobStage(
            jobId,
            (j) => j.copyWith(status: JobStatus.finalizing, progress: 0.98),
          );
        },
        onProgress: ({
          required double progress,
          required double speedRatio,
          required int currentTimeMs,
          required int elapsedSeconds,
          required int estimatedRemainingSeconds,
        }) {
          final idx = _jobs.indexWhere((j) => j.id == jobId);
          if (idx == -1) return;
          if (_jobs[idx].status == JobStatus.cancelling) return;

          _jobs[idx] = _jobs[idx].copyWith(
            progress: progress,
            speedRatio: speedRatio,
            currentTimeMs: currentTimeMs,
            elapsedSeconds: elapsedSeconds,
            estimatedRemainingSeconds: estimatedRemainingSeconds,
          );
          _activeJob = _jobs[idx];
          notifyListeners();

          final percent = (progress * 100).round();
          if (percent != lastNotifPercent && (percent % 5 == 0 || percent >= 95)) {
            lastNotifPercent = percent;
            _notifications.showProgressNotification(
              notificationId: notifId,
              title: 'Converting (${completedJobCount + 1}/$totalJobsCount)',
              fileName: job!.sourceFileName,
              progressPercent: percent,
              speedRatio: speedRatio,
            );
            _updateAndroidForegroundService(
              fileName: job.requestedFileName,
              percent: percent,
            );
          }
        },
      );

      final finalIndex = _jobs.indexWhere((j) => j.id == jobId);
      if (finalIndex == -1) return;

      if (result.success) {
        // Stage 6: COMPLETED
        _jobs[finalIndex] = _jobs[finalIndex].copyWith(
          status: JobStatus.completed,
          progress: 1.0,
          finalOutputPath: result.outputPath,
          outputSizeBytes: result.outputSizeBytes,
          speedRatio: result.averageSpeed,
          processingMethod: result.processingMethod,
          diagnosticLog: result.diagnosticLog,
          completedAt: DateTime.now(),
        );
        await _db.updateJob(_jobs[finalIndex]);
        if (result.outputPath.isNotEmpty) {
          final completedOutPath = result.outputPath;
          final completedFormatExt = _jobs[finalIndex].format.extension;
          if (!kIsWeb && Platform.isAndroid) {
            unawaited(() async {
              String? exportedUri;
              final safTree = await MediaStorageBridge().getPersistedSafOutputDirectory();
              if (safTree != null && safTree.isNotEmpty) {
                exportedUri = await MediaStorageBridge().writeFileToSafTree(
                  treeUri: safTree,
                  sourcePath: completedOutPath,
                  targetName: p.basename(completedOutPath),
                  mimeType: 'audio/$completedFormatExt',
                );
              } else {
                exportedUri =
                    await OutputManager().exportToAndroidPublicMusic(completedOutPath);
              }
              await MediaRepository().registerGeneratedOutput(
                completedOutPath,
                contentUriOverride: exportedUri,
                sourceLocation: MediaSourceLocation.converted,
              );
            }());
          } else {
            unawaited(
              MediaRepository().registerGeneratedOutput(
                completedOutPath,
                sourceLocation: MediaSourceLocation.converted,
              ),
            );
          }
        }
        await _notifications.showCompletionNotification(
          notificationId: notifId,
          title: 'Conversion Complete',
          body:
              '${p.basename(result.outputPath)} (${result.processingMethod})',
        );
      } else if (result.isCancelled || _cancelledQueueJobIds.contains(jobId)) {
        _jobs[finalIndex] = _jobs[finalIndex].copyWith(
          status: JobStatus.cancelled,
          errorMessage: result.errorMessage ?? 'Cancelled by user',
          diagnosticLog: result.diagnosticLog,
          completedAt: DateTime.now(),
        );
        await _db.updateJob(_jobs[finalIndex]);
        await _notifications.cancelNotification(notifId);
      } else {
        _jobs[finalIndex] = _jobs[finalIndex].copyWith(
          status: JobStatus.failed,
          errorMessage: result.errorMessage ?? 'Conversion failed',
          diagnosticLog: result.diagnosticLog,
          completedAt: DateTime.now(),
        );
        await _db.updateJob(_jobs[finalIndex]);
        await _notifications.showCompletionNotification(
          notificationId: notifId,
          title: 'Conversion Failed',
          body: result.errorMessage ?? 'An error occurred during conversion',
        );
      }
    } catch (e) {
      await _markFailed(jobId, e.toString());
    } finally {
      _runningJobIds.remove(jobId);
      _cancelledQueueJobIds.remove(jobId);
      _activeJob = _jobs.where((j) => _runningJobIds.contains(j.id)).firstOrNull;
      notifyListeners();
      _updateAndroidForegroundService();
      unawaited(_processNextInQueue());
    }
  }

  Future<void> _markCancelled(String jobId) async {
    await _updateJobStage(
      jobId,
      (j) => j.copyWith(
        status: JobStatus.cancelled,
        errorMessage: 'Cancelled by user',
        completedAt: DateTime.now(),
      ),
    );
  }

  Future<void> _markFailed(String jobId, String message, {String? log}) async {
    await _updateJobStage(
      jobId,
      (j) => j.copyWith(
        status: JobStatus.failed,
        errorMessage: message,
        diagnosticLog: log,
        completedAt: DateTime.now(),
      ),
    );
  }

  void _updateAndroidForegroundService({String? fileName, int? percent}) {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      if (_runningJobIds.isEmpty) {
        _serviceChannel.invokeMethod('stopForegroundService');
      } else {
        final activeName =
            fileName ?? _activeJob?.requestedFileName ?? 'Converting audio...';
        final pct = percent ?? ((_activeJob?.progress ?? 0.0) * 100).round();
        _serviceChannel.invokeMethod('startOrUpdateForegroundService', {
          'title': 'V2A Audio Studio (${_runningJobIds.length} active, $queuedJobCount queued)',
          'body': '$activeName • $pct%',
          'progress': pct,
        });
      }
    } catch (_) {}
  }
}
