import 'package:flutter/scheduler.dart';

import '../render/transport_clock.dart';
import 'native_audio_engine.dart';

/// 音频时钟：播放位置来自原生音频引擎（采样位置 = 权威时钟），
/// Dart 侧 Ticker 仅负责以刷新率通知重绘，不做时间推进。
class AudioClock implements TransportClock {
  AudioClock({required this.engine, required this.durationSeconds}) {
    _ticker = Ticker(_onTick);
  }

  final NativeAudioEngine engine;

  @override
  final double durationSeconds;

  late final Ticker _ticker;
  final List<VoidCallback> _listeners = <VoidCallback>[];
  double _rate = 1.0;

  @override
  double get positionSeconds => engine.positionSeconds;

  @override
  bool get isPlaying => engine.isPlaying;

  @override
  double get rate => _rate;

  void _onTick(Duration _) {
    _notify();
    if (!engine.isPlaying) {
      // 播到结尾（native 置 playing=0）→ 停掉驱动重绘的 Ticker
      _ticker.stop();
    }
  }

  @override
  void play() {
    engine.play();
    _ticker.stop();
    _ticker.start();
    _notify();
  }

  @override
  void pause() {
    if (!engine.isPlaying) return;
    engine.pause();
    _ticker.stop();
    _notify();
  }

  @override
  void seek(double seconds) {
    engine.seek(seconds);
    _notify();
  }

  @override
  void setRate(double rate) {
    _rate = rate;
    engine.setRate(rate);
  }

  @override
  void addListener(VoidCallback listener) => _listeners.add(listener);

  @override
  void removeListener(VoidCallback listener) => _listeners.remove(listener);

  void _notify() {
    for (final l in List<VoidCallback>.of(_listeners)) {
      l();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    engine.shutdown();
  }
}
