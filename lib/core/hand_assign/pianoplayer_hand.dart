// ignore_for_file: non_constant_identifier_names
/// pianoplayer `Hand` 算法的 Dart 移植。
///
/// 来源: https://github.com/marcomusy/pianoplayer (pianoplayer/hand.py, v3.0.2)
/// 许可证: MIT, Copyright (c) 2017 Marco Musy — 见 THIRD_PARTY_LICENSES。
///
/// 本移植保持原算法逻辑（回溯搜索 + 物理约束剪枝 + 手指移动速度代价），
/// 仅把依赖 `INote` 的字段裁成 [PpNote]。
library;

import 'dart:math' as math;

/// pianoplayer INote 的等价物（只保留算法用到的字段）。
class PpNote {
  PpNote({
    required this.noteID,
    required this.pitch,
    required this.x,
    required this.time,
    required this.duration,
    this.isChord = false,
    this.isBlack = false,
    this.chordID = 0,
    this.chordnr = 0,
    this.NinChord = 0,
    this.fingering = 0,
    this.measure = 0,
  });

  final int noteID;
  final int pitch;
  double x;
  final double time;
  final double duration;
  final bool isChord;
  final bool isBlack;
  final int chordID;
  final int chordnr;
  final int NinChord;
  int fingering;
  final int measure;
  double cost = 0.0;
}

/// Finger-assignment optimizer for one hand over a note sequence.
class Hand {
  Hand({required List<PpNote> noteseq, this.LR = 'right', this.size = 'M'})
      : noteseq = List<PpNote>.of(noteseq) {
    hf = sizeFactor(size);
    frest = <double?>[
      null,
      -7.0 * hf,
      -2.8 * hf,
      0.0 * hf,
      2.8 * hf,
      5.6 * hf,
    ];
    maxSpanCm = 21.0 * hf;
    maxFollowLagCm = 2.5 * hf;
    minFingerGapCm = 0.15 * hf;
    fingerPositions = List<double?>.of(frest);
  }

  static const Map<String, double> _sizeFactors = <String, double>{
    'XXS': 0.33,
    'XS': 0.46,
    'S': 0.64,
    'M': 0.82,
    'L': 1.0,
    'XL': 1.1,
    'XXL': 1.2,
  };

  static double sizeFactor(String size) =>
      _sizeFactors[size] ?? _sizeFactors['M']!;

  /// 和弦内各指对最大跨距（cm，经 hand size 缩放后比较）。
  static const Map<int, double> _chordThresholds = <int, double>{
    34: 5,
    45: 5,
    23: 6,
    24: 7,
    35: 8,
    25: 11,
    12: 12,
    13: 14,
    14: 16,
  };

  final List<PpNote> noteseq;
  String LR;
  final String size;
  late double hf;

  late List<double?> frest;
  final List<double?> weights = <double?>[null, 1.1, 1.0, 1.1, 0.9, 0.8];
  final List<double?> bfactor = <double?>[null, 0.3, 1.0, 1.1, 0.8, 0.7];
  final List<int> fingers = <int>[1, 2, 3, 4, 5];
  List<List<double?>> fingerseq = <List<double?>>[];
  int depth = 9;
  bool autodepth = true;
  bool verbose = false;
  bool preservePostureMemory = false;
  double relocationAlpha = 0.3;
  bool _hasPositionState = false;
  late double maxSpanCm;
  late double maxFollowLagCm;
  late double minFingerGapCm;
  late List<double?> fingerPositions;
  double cost = -1.0;

  List<double?>? _relaxedTargets(int fi, double noteX) {
    final ifx = frest[fi];
    if (ifx == null) return null;
    final targets = List<double?>.filled(6, null);
    for (var j = 1; j <= 5; j++) {
      final jfx = frest[j];
      if (jfx == null) continue;
      targets[j] = (jfx - ifx) + noteX;
    }
    return targets;
  }

  void _applyPositionConstraints(
      List<double?> fp, int fi, double noteX, List<double?> targets) {
    for (var j = 1; j <= 5; j++) {
      if (j == fi) continue;
      final pos = fp[j];
      final target = targets[j];
      if (pos == null || target == null) continue;
      final lag = pos - target;
      if (lag > maxFollowLagCm) {
        fp[j] = target + maxFollowLagCm;
      } else if (lag < -maxFollowLagCm) {
        fp[j] = target - maxFollowLagCm;
      }
    }

    for (var j = 2; j <= 5; j++) {
      final a = fp[j - 1];
      final b = fp[j];
      if (a == null || b == null) continue;
      final minAllowed = a + minFingerGapCm;
      if (b < minAllowed) fp[j] = minAllowed;
    }

    if (fp[1] != null && fp[5] != null) {
      final span = fp[5]! - fp[1]!;
      if (span > maxSpanCm) {
        final limit = maxSpanCm / 2.0;
        for (var j = 1; j <= 5; j++) {
          if (j == fi || fp[j] == null) continue;
          final off = fp[j]! - noteX;
          if (off > limit) {
            fp[j] = noteX + limit;
          } else if (off < -limit) {
            fp[j] = noteX - limit;
          }
        }
      }
    }
    fp[fi] = noteX;
  }

  /// Update finger positions after assigning note index [i].
  void setFingersPositions(
    List<int> fings,
    List<PpNote> notes,
    int i, {
    List<double?>? fingerPositions,
    bool forceRelaxed = false,
  }) {
    final fp = fingerPositions ?? this.fingerPositions;
    var forced = forceRelaxed;
    if (fingerPositions == null) {
      forced = !_hasPositionState;
    }
    final fi = fings[i];
    final noteX = notes[i].x;
    final targets = _relaxedTargets(fi, noteX);
    if (targets == null) return;

    if (forced || !preservePostureMemory) {
      for (var j = 1; j <= 5; j++) {
        fp[j] = targets[j];
      }
      fp[fi] = noteX;
      if (identical(fp, this.fingerPositions)) _hasPositionState = true;
      return;
    }

    for (var j = 1; j <= 5; j++) {
      final target = targets[j];
      if (target == null) {
        fp[j] = null;
        continue;
      }
      if (j == fi) {
        fp[j] = noteX;
        continue;
      }
      final prev = fp[j];
      if (prev == null) {
        fp[j] = target;
      } else {
        fp[j] = relocationAlpha * prev + (1.0 - relocationAlpha) * target;
      }
    }
    _applyPositionConstraints(fp, fi, noteX, targets);
    if (identical(fp, this.fingerPositions)) _hasPositionState = true;
  }

  /// Compute average weighted finger velocity for a candidate fingering.
  double aveVelocity(List<int> fingering, List<PpNote> notes) {
    var chordPenalty = 0.0;
    final chordSeen = <int, List<List<int>>>{};
    for (var i = 0; i < depth; i++) {
      final n = notes[i];
      if (!n.isChord) continue;
      final cid = n.chordID;
      final fi = fingering[i];
      if (fi < 1 || fi > 5) {
        chordPenalty += 1.0e6;
        continue;
      }
      final prior = chordSeen.putIfAbsent(cid, () => <List<int>>[]);
      for (final pp in prior) {
        final pPitch = pp[0];
        final pFinger = pp[1];
        if (fi == pFinger && n.pitch != pPitch) {
          chordPenalty += 1.0e6;
          continue;
        }
        if (LR == 'right') {
          if (n.pitch > pPitch && fi <= pFinger) {
            chordPenalty += 2.0e5;
          } else if (n.pitch < pPitch && fi >= pFinger) {
            chordPenalty += 2.0e5;
          }
        } else {
          if (n.pitch > pPitch && fi >= pFinger) {
            chordPenalty += 2.0e5;
          } else if (n.pitch < pPitch && fi <= pFinger) {
            chordPenalty += 2.0e5;
          }
        }
      }
      prior.add(<int>[n.pitch, fi]);
    }

    final fp = List<double?>.of(fingerPositions);
    setFingersPositions(fingering, notes, 0,
        fingerPositions: fp, forceRelaxed: false);

    var vmean = 0.0;
    for (var i = 1; i < depth; i++) {
      final na = notes[i - 1];
      final nb = notes[i];
      final fb = fingering[i];
      final fingerPos = fp[fb];
      if (fingerPos == null) continue;

      final dx = (nb.x - fingerPos).abs();
      final dt = (nb.time - na.time).abs() + 0.1;
      var v = dx / dt;

      final weight = weights[fb] ?? 1.0;
      if (nb.isBlack) {
        final bf = bfactor[fb] ?? 1.0;
        v /= weight * bf;
      } else {
        v /= weight;
      }
      vmean += v;
      setFingersPositions(fingering, notes, i,
          fingerPositions: fp, forceRelaxed: false);
    }

    return (vmean / (depth - 1)) + chordPenalty;
  }

  /// Return True when a local finger transition is considered invalid/unlikely.
  bool skip(
      int fa, int fb, PpNote na, PpNote nb, double hf, String lr, int level) {
    final xba = nb.x - na.x;

    if (!na.isChord && !nb.isChord) {
      if (fa == fb && xba != 0 && na.duration < 4) return true;
      if (fa > 1) {
        if (fb > 1 && (fb - fa) * xba < 0) return true;
        if (fb == 1 && nb.isBlack && xba > 0) return true;
      } else if (na.isBlack && xba < 0 && fb > 1 && na.duration < 2) {
        return true;
      }
    } else if (na.isChord && nb.isChord && na.chordID == nb.chordID) {
      final axba = xba.abs() * hf / 0.8;
      if (fa == fb) return true;
      if (fa < fb && lr == 'left') return true;
      if (fa > fb && lr == 'right') return true;

      final pairKey = math.min(fa, fb) * 10 + math.max(fa, fb);
      final threshold = _chordThresholds[pairKey];
      if (threshold != null && axba > threshold) return true;
    }
    return false;
  }

  /// Search the best fingering for a 9-note window under local constraints.
  ({List<int> fingers, double cost}) optimizeSeq(
      List<PpNote> nseq, int istart) {
    if (autodepth) {
      if (nseq[0].isChord) {
        depth = math.max(3, nseq[0].NinChord - nseq[0].chordnr + 1);
      } else {
        final tn0 = nseq[0].time;
        for (final i in <int>[4, 5, 6, 7, 8, 9]) {
          depth = i;
          if (nseq[i - 1].time - tn0 > 3.5) break;
        }
      }
    }
    final d = depth;

    final uStart = istart == 0 ? List<int>.of(fingers) : <int>[istart];
    var bestFingering = List<int>.filled(9, 0);
    var minvel = 1.0e10;
    final candidate = List<int>.filled(9, 0);

    void backtrack(int level) {
      if (level == d) {
        final velocity = aveVelocity(candidate, nseq);
        if (velocity < minvel) {
          minvel = velocity;
          bestFingering = List<int>.of(candidate);
        }
        return;
      }

      final choices = level == 0 ? uStart : fingers;
      for (final finger in choices) {
        if (level > 0 &&
            skip(candidate[level - 1], finger, nseq[level - 1], nseq[level], hf,
                LR, level + 1)) {
          continue;
        }
        candidate[level] = finger;
        backtrack(level + 1);
      }
    }

    backtrack(0);
    if (minvel >= 1.0e10) {
      final fallbackFinger = uStart.isNotEmpty ? uStart[0] : 3;
      bestFingering = List<int>.filled(9, fallbackFinger);
      minvel = aveVelocity(bestFingering, nseq);
    }
    return (fingers: bestFingering, cost: minvel);
  }

  int _enforceChordGroupConsistency(int index, int finger) {
    if (finger < 1 || finger > 5) return finger;
    final note = noteseq[index];
    if (!note.isChord) return finger;

    final cid = note.chordID;
    final notePitch = note.pitch;
    final peers = <List<int>>[];
    for (var i = 0; i < index; i++) {
      final prev = noteseq[i];
      if (!prev.isChord) continue;
      if (prev.chordID != cid) continue;
      final pf = prev.fingering.abs();
      if (pf < 1 || pf > 5) continue;
      peers.add(<int>[prev.pitch, pf]);
    }
    if (peers.isEmpty) return finger;

    final used = peers.map((e) => e[1]).toSet();
    var candidates = <int>[
      for (var f = 1; f <= 5; f++)
        if (!used.contains(f)) f,
    ];
    if (candidates.isEmpty) candidates = <int>[finger];

    final scored = <List<int>>[];
    for (final cand in candidates) {
      var penalty = 0;
      for (final peer in peers) {
        final peerPitch = peer[0];
        final peerFinger = peer[1];
        if (LR == 'right') {
          if (notePitch > peerPitch && cand <= peerFinger) {
            penalty += 100 + (peerFinger - cand);
          } else if (notePitch < peerPitch && cand >= peerFinger) {
            penalty += 100 + (cand - peerFinger);
          }
        } else {
          if (notePitch > peerPitch && cand >= peerFinger) {
            penalty += 100 + (cand - peerFinger);
          } else if (notePitch < peerPitch && cand <= peerFinger) {
            penalty += 100 + (peerFinger - cand);
          }
        }
      }
      scored.add(<int>[penalty, (cand - finger).abs(), cand]);
    }
    scored.sort((a, b) {
      if (a[0] != b[0]) return a[0].compareTo(b[0]);
      if (a[1] != b[1]) return a[1].compareTo(b[1]);
      return a[2].compareTo(b[2]);
    });
    return scored.first[2];
  }

  /// Generate fingering assignments for the configured note sequence.
  void generate({
    int startMeasure = 0,
    int nmeasures = 1000,
    void Function(int processed, int total, int measure)? showProgress,
  }) {
    final initialAutodepth = autodepth;
    final initialDepth = depth;
    List<double>? originalX;

    if (LR == 'left') {
      originalX = <double>[for (final n in noteseq) n.x];
      for (final n in noteseq) {
        n.x = -n.x;
      }
    }

    fingerseq = <List<double?>>[];
    try {
      fingerPositions = List<double?>.of(frest);
      _hasPositionState = false;
      var startFinger = 0;
      var out = <int>[];
      var vel = 0.0;
      final nTotal = noteseq.length;
      final maxMeasure = startMeasure + nmeasures - 1;
      depth = math.max(3, math.min(depth, 9));

      var effectiveTotal = 0;
      for (final note in noteseq) {
        if (note.measure != 0) {
          if (note.measure < startMeasure) continue;
          if (note.measure > maxMeasure) break;
        }
        effectiveTotal++;
      }
      var processedCount = 0;

      for (var i = 0; i < nTotal; i++) {
        final an = noteseq[i];
        if (an.measure != 0) {
          if (an.measure < startMeasure) continue;
          if (an.measure > maxMeasure) break;
        }
        processedCount++;

        if (i > nTotal - 11) {
          if (autodepth) {
            autodepth = false;
            depth = math.max(3, math.min(9, nTotal - i));
          }
        }

        var nineNotes = noteseq.sublist(i, math.min(i + 9, nTotal));
        if (nineNotes.isNotEmpty && nineNotes.length < 9) {
          nineNotes = <PpNote>[
            ...nineNotes,
            ...List<PpNote>.filled(9 - nineNotes.length, nineNotes.last),
          ];
        }
        if (nineNotes.isEmpty) break;

        var anchoredFinger = 0;
        final rawFinger = an.fingering;
        if (rawFinger >= 1 && rawFinger <= 5) anchoredFinger = rawFinger;

        if (anchoredFinger != 0) {
          an.fingering = anchoredFinger;
          final res = optimizeSeq(nineNotes, anchoredFinger);
          out = List<int>.of(res.fingers);
          vel = res.cost;
          startFinger = out.length > 1 ? out[1] : anchoredFinger;
          setFingersPositions(out, nineNotes, 0);
          fingerseq.add(List<double?>.of(fingerPositions));
          an.cost = vel;
          showProgress?.call(processedCount, effectiveTotal, an.measure);
          continue;
        }

        var bestFinger = 0;
        if (i > nTotal - 10) {
          if (out.length > 1) {
            bestFinger = out.removeAt(1);
            out[0] = bestFinger;
            startFinger = out.length > 1 ? out[1] : bestFinger;
          } else {
            final res = optimizeSeq(nineNotes, startFinger);
            out = List<int>.of(res.fingers);
            vel = res.cost;
            bestFinger = out[0];
            startFinger = out.length > 1 ? out[1] : out[0];
          }
        } else {
          final res = optimizeSeq(nineNotes, startFinger);
          out = List<int>.of(res.fingers);
          vel = res.cost;
          bestFinger = out[0];
          startFinger = out.length > 1 ? out[1] : out[0];
        }

        bestFinger = _enforceChordGroupConsistency(i, bestFinger);
        out[0] = bestFinger;
        an.fingering = bestFinger;
        setFingersPositions(out, nineNotes, 0);
        fingerseq.add(List<double?>.of(fingerPositions));
        an.cost = vel;

        showProgress?.call(processedCount, effectiveTotal, an.measure);
      }
    } finally {
      autodepth = initialAutodepth;
      depth = initialDepth;
      if (originalX != null) {
        for (var i = 0; i < noteseq.length; i++) {
          noteseq[i].x = originalX[i];
        }
      }
    }
  }
}
