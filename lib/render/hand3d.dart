// 自写的软件 3D 手部渲染（无第三方引擎 / 无外部模型）
//
//  - 几何：手掌/大鱼际/手腕 = 椭球网格；五指 = 带半径的管状网格（rings × sides）
//  - 投影：弱透视  s = 1 + z/focal
//  - 光照：Lambert（顶点法线 · 平行光），皮肤色在 暗/基/亮 三段间插值
//  - 排序：画家算法（三角形平均 z 由远到近）
//  - 绘制：一次性 Canvas.drawVertices（逐顶点色，单个 draw call）
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:midi_waterfall/core/document/song.dart';

import 'hand_painter.dart' show easeOutCubic, handPoseAt;
import 'layout_strategy.dart';
import 'waterfall_config.dart';

class _V3 {
  const _V3(this.x, this.y, this.z);
  final double x;
  final double y;
  final double z;

  _V3 operator +(_V3 o) => _V3(x + o.x, y + o.y, z + o.z);
  _V3 operator -(_V3 o) => _V3(x - o.x, y - o.y, z - o.z);
  _V3 operator *(double s) => _V3(x * s, y * s, z * s);
  double dot(_V3 o) => x * o.x + y * o.y + z * o.z;
  _V3 cross(_V3 o) =>
      _V3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);
  double get len => math.sqrt(x * x + y * y + z * z);
  _V3 get norm {
    final l = len;
    return l < 1e-9 ? const _V3(0, 0, 0) : _V3(x / l, y / l, z / l);
  }
}

class _Tri3 {
  _Tri3(this.p, this.c, this.z);
  final List<_V3> p;
  final List<Color> c;
  final double z;
}

class _MeshBuilder {
  final List<_Tri3> tris = <_Tri3>[];
  late Color Function(_V3) shade;

  void _tri(_V3 a, Color ca, _V3 b, Color cb, _V3 c, Color cc) {
    tris.add(_Tri3(<_V3>[a, b, c], <Color>[ca, cb, cc], (a.z + b.z + c.z) / 3));
  }

  void quad(_V3 a, _V3 na, _V3 b, _V3 nb, _V3 c, _V3 nc, _V3 d, _V3 nd) {
    _tri(a, shade(na), b, shade(nb), c, shade(nc));
    _tri(a, shade(na), c, shade(nc), d, shade(nd));
  }

  void tri(_V3 a, _V3 na, _V3 b, _V3 nb, _V3 c, _V3 nc) {
    _tri(a, shade(na), b, shade(nb), c, shade(nc));
  }
}

/// 椭球网格（经纬环带）。
void _addEllipsoid(
  _MeshBuilder mb,
  double cx,
  double cy,
  double cz,
  double rx,
  double ry,
  double rz, {
  int lat = 5,
  int lon = 8,
}) {
  final grid = <List<_V3>>[];
  final ngrid = <List<_V3>>[];
  for (var i = 0; i <= lat; i++) {
    final phi = -math.pi / 2 + math.pi * i / lat;
    final cphi = math.cos(phi);
    final sphi = math.sin(phi);
    final row = <_V3>[];
    final nrow = <_V3>[];
    for (var j = 0; j <= lon; j++) {
      final th = 2 * math.pi * j / lon;
      final cth = math.cos(th);
      final sth = math.sin(th);
      row.add(_V3(cx + rx * cphi * cth, cy + ry * sphi, cz + rz * cphi * sth));
      nrow.add(_V3(cphi * cth / rx, sphi / ry, cphi * sth / rz).norm);
    }
    grid.add(row);
    ngrid.add(nrow);
  }
  for (var i = 0; i < lat; i++) {
    for (var j = 0; j < lon; j++) {
      mb.quad(
        grid[i][j],
        ngrid[i][j],
        grid[i][j + 1],
        ngrid[i][j + 1],
        grid[i + 1][j + 1],
        ngrid[i + 1][j + 1],
        grid[i + 1][j],
        ngrid[i + 1][j],
      );
    }
  }
}

/// 写实感手指：二次贝塞尔中心线（中段向上/向观察者拱起，暗示指节弯曲）+ 变半径截面
/// （基部粗 → 指尖细、指节处略鼓、指尖收圆）。不再是等粗直管。
void _addFinger(
  _MeshBuilder mb,
  _V3 p0,
  _V3 p3, {
  required double baseRadius,
  int sides = 10,
  int samples = 12,
}) {
  final chord = p3 - p0;
  final len = chord.len;
  if (len < 1e-3) return;
  final mid = (p0 + p3) * 0.5;
  // 控制点：向上（屏幕 y 负）+ 向观察者（z 正）拱 → 手指弯曲
  final ctrl = _V3(mid.x, mid.y - len * 0.16, mid.z + len * 0.22);

  final center = <_V3>[];
  final tangent = <_V3>[];
  for (var i = 0; i <= samples; i++) {
    final t = i / samples;
    final a = (1 - t) * (1 - t);
    final b = 2 * (1 - t) * t;
    final c = t * t;
    center.add(p0 * a + ctrl * b + p3 * c);
    final tt = ((ctrl - p0) * (2 * (1 - t)) + (p3 - ctrl) * (2 * t)).norm;
    tangent.add(tt);
  }

  double radiusAt(double t) {
    var r = baseRadius * (1 - 0.30 * t);
    r *= 1 + 0.07 * math.exp(-math.pow((t - 0.33) / 0.09, 2));
    r *= 1 + 0.05 * math.exp(-math.pow((t - 0.66) / 0.08, 2));
    if (t > 0.80) {
      final u = (t - 0.80) / 0.20;
      r *= math.sqrt(math.max(0.0, 1 - u * u));
    }
    return r;
  }

  final ringPts = <List<_V3>>[];
  final ringNrm = <List<_V3>>[];
  for (var i = 0; i < samples; i++) {
    final t = i / samples;
    final cpos = center[i];
    final d = tangent[i];
    var u = d.cross(const _V3(0, 0, 1));
    if (u.len < 1e-3) u = d.cross(const _V3(1, 0, 0));
    u = u.norm;
    final v = d.cross(u).norm;
    final r = radiusAt(t);
    final pts = <_V3>[];
    final nrm = <_V3>[];
    for (var j = 0; j < sides; j++) {
      final ang = 2 * math.pi * j / sides;
      final rad = (u * math.cos(ang) + v * math.sin(ang)).norm;
      pts.add(cpos + rad * r);
      nrm.add(rad);
    }
    ringPts.add(pts);
    ringNrm.add(nrm);
  }

  for (var i = 0; i + 1 < ringPts.length; i++) {
    for (var j = 0; j < sides; j++) {
      final j2 = (j + 1) % sides;
      mb.quad(
        ringPts[i][j],
        ringNrm[i][j],
        ringPts[i][j2],
        ringNrm[i][j2],
        ringPts[i + 1][j2],
        ringNrm[i + 1][j2],
        ringPts[i + 1][j],
        ringNrm[i + 1][j],
      );
    }
  }
  // 指尖圆帽
  final last = ringPts.length - 1;
  final tipNormal = tangent[samples];
  for (var j = 0; j < sides; j++) {
    final j2 = (j + 1) % sides;
    mb.tri(
      ringPts[last][j],
      ringNrm[last][j],
      ringPts[last][j2],
      ringNrm[last][j2],
      p3,
      tipNormal,
    );
  }
}

/// 软件 3D 渲染双手（签名与旧 paintHands 一致，由 hand_painter.paintHands 委托调用）。
void paintHands3D(
  Canvas canvas,
  Size size,
  WaterfallConfig config,
  Song song,
  int nowTick, {
  required Color leftColor,
  required Color rightColor,
  Color? leftPalmColor,
  Color? rightPalmColor,
  bool showLeft = true,
  bool showRight = true,
}) {
  const LayoutStrategy strategy = VerticalLayout();
  final kb = strategy.keyboardRect(size, config);
  final kbH = kb.height;
  if (kbH <= 0) return;
  final keyW = config.keyWidth(size.width);

  final mb = _MeshBuilder();
  final lightDir = const _V3(-0.45, -0.55, 0.7).norm;

  for (final hand in Hand.values) {
    if (hand == Hand.left && !showLeft) continue;
    if (hand == Hand.right && !showRight) continue;
    final pose = handPoseAt(song, nowTick, hand);
    if (pose == null) continue;

    final color = hand == Hand.left ? leftColor : rightColor;
    final darkTheme = color.computeLuminance() > 0.5;
    final skinBase = Color.lerp(
        darkTheme ? const Color(0xFFC9936D) : const Color(0xFFE7B18C),
        color,
        0.14)!;
    final skinLight = Color.lerp(skinBase, const Color(0xFFFFF3E4), 0.5)!;
    final skinShadow = Color.lerp(skinBase, const Color(0xFF4A2E20), 0.42)!;

    final halfDir = (lightDir + const _V3(0, 0, 1)).norm;
    mb.shade = (n) {
      final d = math.max(0.0, n.dot(lightDir));
      final t = (0.2 + 0.8 * d).clamp(0.0, 1.0);
      final base = t < 0.5
          ? Color.lerp(skinShadow, skinBase, t * 2)!
          : Color.lerp(skinBase, skinLight, (t - 0.5) * 2)!;
      // 高光（Blinn-Phong）
      final spec =
          math.pow(math.max(0.0, n.dot(halfDir)), 24).toDouble() * 0.38;
      return Color.lerp(base, const Color(0xFFFFF7EE), spec.clamp(0.0, 1.0))!;
    };

    final sign = hand == Hand.right ? 1.0 : -1.0;
    final anchorX = config.keyCenterX(pose.anchorKey, size.width);
    final span = keyW * 1.45;
    final knuckleY = kb.top + kbH * 0.70;
    final hoverTipY = kb.top + kbH * 0.56;
    final pressedTipY = kb.top + kbH * 0.40;

    // 手掌 / 大鱼际 / 手腕（椭球）
    _addEllipsoid(mb, anchorX, kb.top + kbH * 0.80, 0, span * 2.2, kbH * 0.17,
        span * 1.15);
    _addEllipsoid(mb, anchorX + sign * -1.9 * span, kb.top + kbH * 0.75, 0,
        span * 1.05, kbH * 0.10, span * 1.0);
    _addEllipsoid(mb, anchorX, kb.top + kbH * 0.93, 0, span * 1.35, kbH * 0.13,
        span * 0.85);

    const lengths = <double>[0, 0.62, 0.92, 1.0, 0.94, 0.78];
    const widths = <double>[0, 1.0, 0.92, 0.95, 0.90, 0.78];
    const tilts = <double>[0, -0.50, -0.10, 0.0, 0.08, 0.20];

    for (var f = 1; f <= 5; f++) {
      final fp = pose.fingers[f];
      final kx = anchorX + sign * (f - 3) * span;
      final ky = knuckleY +
          (f == 3 ? -kbH * 0.015 : (f == 2 || f == 4 ? 0.0 : kbH * 0.02));
      final knuckle = _V3(kx, ky, 0);
      // 指根（MCP）隆起
      _addEllipsoid(mb, kx, ky, 0, span * 0.33, span * 0.33, span * 0.33,
          lat: 3, lon: 6);

      double tx;
      double ty;
      double tz;
      if (fp.key != null) {
        tx = config.keyCenterX(fp.key!, size.width);
        final eased = easeOutCubic(fp.press);
        ty = hoverTipY + (pressedTipY - hoverTipY) * eased;
        tz = 26 * (1 - eased); // 按下 → z→0 贴近键面
      } else {
        final angle = sign * tilts[f];
        final len = kbH * 0.17 * lengths[f];
        tx = kx + math.sin(angle) * len;
        ty = ky - math.cos(angle) * len;
        tz = 10;
      }
      final tip = _V3(tx, ty, tz);
      final w = span * 0.62 * widths[f];
      _addFinger(mb, knuckle, tip, baseRadius: w * 0.52);
    }
  }

  if (mb.tris.isEmpty) return;
  // 画家算法：z 大的（靠近观察者）后画
  mb.tris.sort((a, b) => b.z.compareTo(a.z));

  final n = mb.tris.length;
  final positions = Float32List(n * 6);
  final colors = Int32List(n * 3);
  final cx = size.width / 2;
  final cy = kb.top + kbH * 0.5;
  const focal = 620.0;
  var pi = 0;
  var ci = 0;
  for (final t in mb.tris) {
    for (var k = 0; k < 3; k++) {
      final p = t.p[k];
      final s = 1 + p.z / focal;
      positions[pi++] = cx + (p.x - cx) * s;
      positions[pi++] = cy + (p.y - cy) * s;
      colors[ci++] = t.c[k].toARGB32();
    }
  }
  final vertices =
      Vertices.raw(VertexMode.triangles, positions, colors: colors);
  canvas.drawVertices(vertices, BlendMode.srcOver, Paint()..isAntiAlias = true);
}
