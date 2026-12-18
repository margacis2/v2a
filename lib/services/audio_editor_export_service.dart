import 'dart:io';
import '../models/conversion_config.dart';
import 'audio_editor_controller.dart';
import 'conversion_engine.dart';

class AudioEditorExportService {
  static final AudioEditorExportService _instance =
      AudioEditorExportService._internal();
  factory AudioEditorExportService() => _instance;
  AudioEditorExportService._internal();

  /// Exports a single edited region with millisecond boundaries and fades.
  Future<ConversionResult> exportSingleRegion({
    required String sourcePath,
    required String outputDirectory,
    required String baseName,
    required AudioFormat format,
    required AudioRegion region,
    int audioStreamIndex = 0,
    double volumeGainDb = 0.0,
    bool normalizeLoudness = false,
    void Function(double progress)? onProgress,
  }) {
    return ConversionEngine().trimAudioFile(
      sourcePath: sourcePath,
      outputDirectory: outputDirectory,
      baseName: baseName,
      format: format,
      startMs: region.startMs,
      endMs: region.endMs,
      audioStreamIndex: audioStreamIndex,
      volumeGainDb: volumeGainDb,
      normalizeLoudness: normalizeLoudness,
      fadeInSec: region.fadeInSec,
      fadeOutSec: region.fadeOutSec,
      onProgress: onProgress,
    );
  }

  /// Exports multiple selected regions as individual audio files.
  Future<List<ConversionResult>> exportMultipleRegions({
    required String sourcePath,
    required String outputDirectory,
    required String baseName,
    required AudioFormat format,
    required List<AudioRegion> regions,
    int audioStreamIndex = 0,
    double volumeGainDb = 0.0,
    bool normalizeLoudness = false,
    void Function(int currentIndex, int total, double progress)? onProgress,
  }) async {
    final results = <ConversionResult>[];
    for (int i = 0; i < regions.length; i++) {
      final region = regions[i];
      final partName = '${baseName}_part${i + 1}';
      final res = await exportSingleRegion(
        sourcePath: sourcePath,
        outputDirectory: outputDirectory,
        baseName: partName,
        format: format,
        region: region,
        audioStreamIndex: audioStreamIndex,
        volumeGainDb: volumeGainDb,
        normalizeLoudness: normalizeLoudness,
        onProgress: (p) => onProgress?.call(i, regions.length, p),
      );
      results.add(res);
    }
    return results;
  }

  /// Extracts multiple regions and merges them seamlessly into one output file.
  Future<ConversionResult> mergeRegionsToSingleFile({
    required String sourcePath,
    required String outputDirectory,
    required String baseName,
    required AudioFormat format,
    required List<AudioRegion> regions,
    int audioStreamIndex = 0,
    int bitrateKbps = 192,
    void Function(double progress)? onProgress,
  }) async {
    if (regions.isEmpty) {
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: 'No regions selected to merge',
      );
    }

    if (regions.length == 1) {
      return exportSingleRegion(
        sourcePath: sourcePath,
        outputDirectory: outputDirectory,
        baseName: baseName,
        format: format,
        region: regions.first,
        audioStreamIndex: audioStreamIndex,
        onProgress: onProgress,
      );
    }

    final tempStageDir = await Directory.systemTemp.createTemp('v2a_merge_');
    final segmentPaths = <String>[];

    try {
      for (int i = 0; i < regions.length; i++) {
        final region = regions[i];
        // Render intermediate segments as WAV so concat filter merges sample-accurately
        final segRes = await ConversionEngine().trimAudioFile(
          sourcePath: sourcePath,
          outputDirectory: tempStageDir.path,
          baseName: 'seg_$i',
          format: AudioFormat.wav,
          startMs: region.startMs,
          endMs: region.endMs,
          audioStreamIndex: audioStreamIndex,
          fadeInSec: region.fadeInSec,
          fadeOutSec: region.fadeOutSec,
          onProgress: (prog) {
            final overall = ((i + prog) / (regions.length + 1)).clamp(0.0, 0.85);
            onProgress?.call(overall);
          },
        );
        if (!segRes.success) {
          return ConversionResult(
            success: false,
            outputPath: '',
            errorMessage: 'Failed preparing segment ${i + 1}: ${segRes.errorMessage}',
          );
        }
        segmentPaths.add(segRes.outputPath);
      }

      onProgress?.call(0.9);
      return await ConversionEngine().mergeAudioSegments(
        segmentPaths: segmentPaths,
        outputDirectory: outputDirectory,
        baseName: baseName,
        format: format,
        bitrateKbps: bitrateKbps,
        onProgress: onProgress,
      );
    } finally {
      try {
        if (await tempStageDir.exists()) {
          await tempStageDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  /// Merges multiple separate external audio files into a single continuous file.
  Future<ConversionResult> mergeAudioFiles({
    required List<String> filePaths,
    required String outputDirectory,
    required String baseName,
    required AudioFormat format,
    int bitrateKbps = 192,
    void Function(double progress)? onProgress,
  }) async {
    if (filePaths.length < 2) {
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: 'Select at least 2 audio files to merge',
      );
    }
    return ConversionEngine().mergeAudioSegments(
      segmentPaths: filePaths,
      outputDirectory: outputDirectory,
      baseName: baseName,
      format: format,
      bitrateKbps: bitrateKbps,
      onProgress: onProgress,
    );
  }
}
