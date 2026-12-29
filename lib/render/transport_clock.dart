/// 播放时钟：M2 为模拟时钟（Ticker 驱动），M3 起由音频引擎的采样时钟接管。
///
/// 设计约束：时钟是唯一的时间权威；渲染层每帧只读 [positionSeconds]，
/// 不经状态管理框架逐帧广播，避免整树重建。
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

abstract class TransportClock implements Listenable {
  double get positionSeconds;

  double get durationSeconds;

  bool get isPlaying;

  void play();

  void pause();

  void seek(double seconds);

  /// 播放速度倍率（1.0 = 原速；BPM 百分比 / 100）。
  double get rate;

  void setRate(double rate);

  void dispose();
}

/// 模拟时钟：仅用于 M2（无音频引擎时）验证渲染与交互。
class SimulatedClock implements TransportClock {
  SimulatedClock({required this.durationSeconds}) {
    _ticker = Ticker(_onTick);
  }

  @override
  final double durationSeconds;

  late final Ticker _ticker;
  final List<VoidCallback> _listeners = <VoidCallback>[];
  double _position = 0;
  double _startPosition = 0;
  bool _playing = false;
  double _rate = 1.0;

  @override
  double get positionSeconds => _position;

  @override
  bool get isPlaying => _playing;

  @override
  double get rate => _rate;

  @override
  void setRate(double rate) {
    if (rate == _rate) return;
    _rate = rate;
    if (_playing) {
      _startPosition = _position;
      _ticker.stop();
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    _position = math.min(
      durationSeconds,
      _startPosition + elapsed.inMicroseconds / 1e6 * _rate,
    );
    if (_position >= durationSeconds) {
      pause();
    }
    _notify();
  }

  @override
  void play() {
    if (_playing) return;
    if (_position >= durationSeconds) _position = 0;
    _startPosition = _position;
    _playing = true;
    _ticker.stop();
    _ticker.start();
    _notify();
  }

  @override
  void pause() {
    if (!_playing) return;
    _playing = false;
    _ticker.stop();
    _notify();
  }

  @override
  void seek(double seconds) {
    _position = seconds.clamp(0, durationSeconds).toDouble();
    _startPosition = _position;
    if (_playing) {
      _ticker.stop();
      _ticker.start();
    }
    _notify();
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
  }
}
