// 将 Blender Studio Human Base Meshes (CC0) 写实男性手模转换为 SEEPIANO 标准 16 骨 .glb。
//
// 流程：
// 1. 解析源 GLB（17 骨：forearm + hand + 5×3 指骨），合并 forearm 权重到 Wrist；
// 2. 转换到 SEEPIANO 标准右手钢琴坐标系（+X 右/小指，+Y 向前朝命中线，+Z 向上离键，手掌朝 -Z），
//    并按真实成年男性钢琴手比例缩放（1 单位 = 1 白键宽 = 23.5mm）；
// 3. 在手腕下方（保留尺骨腕突）干净裁切前臂，并封口避免底边破洞；
// 4. Garland-Heckbert QEM（二次误差度量）保特征边坍缩轻量化至 ~4,200 面（保留骨节、肌腱与指甲轮廓，
//    同步融合蒙皮权重），重算平滑法线；
// 5. 烘焙 16 根规范平移动画骨骼（rest_local 仅平移、IBM 精确逆平移），输出紧凑单文件 GLB，
//    并打印可直接填入 `lib/render/hand_kinematics.dart` 的精确骨骼几何常量。
//
// 用法：
//   dart run tool/convert_blender_hand_glb.dart [source_glb] [out_glb] [target_tris]

import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const List<String> _kCanonicalNames = <String>[
  'Wrist',
  'Thumb_01',
  'Thumb_02',
  'Thumb_03',
  'Index_01',
  'Index_02',
  'Index_03',
  'Middle_01',
  'Middle_02',
  'Middle_03',
  'Ring_01',
  'Ring_02',
  'Ring_03',
  'Pinky_01',
  'Pinky_02',
  'Pinky_03',
];

const List<int> _kCanonicalParents = <int>[
  -1, // 0 Wrist
  0, 1, 2, // 1..3 Thumb
  0, 4, 5, // 4..6 Index
  0, 7, 8, // 7..9 Middle
  0, 10, 11, // 10..12 Ring
  0, 13, 14, // 13..15 Pinky
];

class _Vec3 {
  _Vec3(this.x, this.y, this.z);
  double x, y, z;

  _Vec3 operator +(_Vec3 o) => _Vec3(x + o.x, y + o.y, z + o.z);
  _Vec3 operator -(_Vec3 o) => _Vec3(x - o.x, y - o.y, z - o.z);
  _Vec3 operator *(double s) => _Vec3(x * s, y * s, z * s);
  double dot(_Vec3 o) => x * o.x + y * o.y + z * o.z;
  _Vec3 cross(_Vec3 o) =>
      _Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);
  double get len => math.sqrt(x * x + y * y + z * z);
  _Vec3 normalized() {
    final l = len;
    return l > 1e-10 ? _Vec3(x / l, y / l, z / l) : _Vec3(0, 0, 1);
  }
}

/// 4x4 对称二次误差矩阵（仅存上三角 10 个元素）
class _Quadric {
  final Float64List q = Float64List(10);

  void addPlane(double a, double b, double c, double d, [double w = 1.0]) {
    q[0] += w * a * a;
    q[1] += w * a * b;
    q[2] += w * a * c;
    q[3] += w * a * d;
    q[4] += w * b * b;
    q[5] += w * b * c;
    q[6] += w * b * d;
    q[7] += w * c * c;
    q[8] += w * c * d;
    q[9] += w * d * d;
  }

  void add(_Quadric o) {
    for (var i = 0; i < 10; i++) {
      q[i] += o.q[i];
    }
  }

  static _Quadric sum(_Quadric a, _Quadric b) {
    final r = _Quadric();
    for (var i = 0; i < 10; i++) {
      r.q[i] = a.q[i] + b.q[i];
    }
    return r;
  }

  double eval(double x, double y, double z) {
    final e = q[0] * x * x +
        2 * q[1] * x * y +
        2 * q[2] * x * z +
        2 * q[3] * x +
        q[4] * y * y +
        2 * q[5] * y * z +
        2 * q[6] * y +
        q[7] * z * z +
        2 * q[8] * z +
        q[9];
    return e < 0 ? 0.0 : e;
  }

  /// 尝试求解最优坍缩点，若奇异则返回 null
  _Vec3? solveOptimal() {
    final a00 = q[0], a01 = q[1], a02 = q[2];
    final a11 = q[4], a12 = q[5], a22 = q[7];
    final b0 = -q[3], b1 = -q[6], b2 = -q[8];
    final det = a00 * (a11 * a22 - a12 * a12) -
        a01 * (a01 * a22 - a12 * a02) +
        a02 * (a01 * a12 - a11 * a02);
    if (det.abs() < 1e-10) return null;
    final inv = 1.0 / det;
    final x = (b0 * (a11 * a22 - a12 * a12) -
            a01 * (b1 * a22 - a12 * b2) +
            a02 * (b1 * a12 - a11 * b2)) *
        inv;
    final y = (a00 * (b1 * a22 - a12 * b2) -
            b0 * (a01 * a22 - a12 * a02) +
            a02 * (a01 * b2 - b1 * a02)) *
        inv;
    final z = (a00 * (a11 * b2 - b1 * a12) -
            a01 * (a01 * b2 - b1 * a02) +
            b0 * (a01 * a12 - a11 * a02)) *
        inv;
    if (!x.isFinite || !y.isFinite || !z.isFinite) return null;
    return _Vec3(x, y, z);
  }
}

class _CollapseCandidate {
  _CollapseCandidate(
      this.u, this.v, this.uVer, this.vVer, this.pos, this.cost, this.t);
  final int u, v;
  final int uVer, vVer;
  final _Vec3 pos;
  final double cost;
  final double t; // u..v 插值系数 0..1 用于融合蒙皮权重
}

/// 最小堆（用于 QEM 边坍缩优先队列）
class _MinHeap {
  final List<_CollapseCandidate> _a = <_CollapseCandidate>[];
  bool get isNotEmpty => _a.isNotEmpty;

  void push(_CollapseCandidate c) {
    _a.add(c);
    var i = _a.length - 1;
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (_a[p].cost <= _a[i].cost) break;
      final tmp = _a[p];
      _a[p] = _a[i];
      _a[i] = tmp;
      i = p;
    }
  }

  _CollapseCandidate pop() {
    final top = _a[0];
    final last = _a.removeLast();
    if (_a.isNotEmpty) {
      _a[0] = last;
      var i = 0;
      final n = _a.length;
      while (true) {
        final l = i * 2 + 1;
        final r = l + 1;
        var s = i;
        if (l < n && _a[l].cost < _a[s].cost) s = l;
        if (r < n && _a[r].cost < _a[s].cost) s = r;
        if (s == i) break;
        final tmp = _a[i];
        _a[i] = _a[s];
        _a[s] = tmp;
        i = s;
      }
    }
    return top;
  }
}

class _SkinMesh {
  _SkinMesh(this.pos, this.uv, this.jidx, this.jwgt, this.tris);
  List<_Vec3> pos;
  List<List<double>> uv; // 每个顶点 [u, v] 解剖流向坐标（跟随五指与手背肌腱走向）
  List<List<int>> jidx; // 每个顶点 4 个规范骨骼索引
  List<List<double>> jwgt; // 每个顶点 4 个归一化权重
  List<List<int>> tris; // [a, b, c]
}

List<(int, double)> _blendSkinWeights(
  List<int> j0,
  List<double> w0,
  List<int> j1,
  List<double> w1,
  double t,
) {
  final map = <int, double>{};
  final a = 1.0 - t;
  final b = t;
  for (var k = 0; k < 4; k++) {
    if (w0[k] > 1e-6) map[j0[k]] = (map[j0[k]] ?? 0.0) + w0[k] * a;
    if (w1[k] > 1e-6) map[j1[k]] = (map[j1[k]] ?? 0.0) + w1[k] * b;
  }
  final entries = map.entries.toList()
    ..sort((x, y) => y.value.compareTo(x.value));
  final top = entries.take(4).toList();
  final sum = top.fold<double>(0.0, (s, e) => s + e.value);
  final out = <(int, double)>[];
  for (final e in top) {
    out.add((e.key, sum > 1e-6 ? e.value / sum : 0.0));
  }
  while (out.length < 4) {
    out.add((0, 0.0));
  }
  return out;
}

/// Garland-Heckbert QEM 边坍缩减面（保持手腕边界与关节/指甲精细特征）
_SkinMesh _decimateQem(_SkinMesh mesh, int targetTris) {
  final nVerts = mesh.pos.length;
  final nTris = mesh.tris.length;
  if (nTris <= targetTris) return mesh;

  final vPos = List<_Vec3>.generate(
      nVerts, (i) => _Vec3(mesh.pos[i].x, mesh.pos[i].y, mesh.pos[i].z));
  final vUv = List<List<double>>.generate(nVerts, (i) => List.of(mesh.uv[i]));
  final vJidx = List<List<int>>.generate(nVerts, (i) => List.of(mesh.jidx[i]));
  final vJwgt =
      List<List<double>>.generate(nVerts, (i) => List.of(mesh.jwgt[i]));
  final vAlive = Uint8List(nVerts)..fillRange(0, nVerts, 1);
  final vVer = Int32List(nVerts);
  final vTris = List<HashSet<int>>.generate(nVerts, (_) => HashSet<int>());
  final vQuad = List<_Quadric>.generate(nVerts, (_) => _Quadric());

  final triVerts =
      List<List<int>>.generate(nTris, (i) => List.of(mesh.tris[i]));
  final triAlive = Uint8List(nTris)..fillRange(0, nTris, 1);

  // 统计每条无向边被多少三角形共享（1 = 边界边）
  final edgeCount = HashMap<int, int>();
  int edgeKey(int a, int b) => a < b ? (a << 20) | b : (b << 20) | a;

  for (var t = 0; t < nTris; t++) {
    final tri = triVerts[t];
    final a = tri[0], b = tri[1], c = tri[2];
    vTris[a].add(t);
    vTris[b].add(t);
    vTris[c].add(t);

    final pa = vPos[a], pb = vPos[b], pc = vPos[c];
    final nRaw = (pb - pa).cross(pc - pa);
    final area2 = nRaw.len;
    if (area2 > 1e-10) {
      final n = nRaw * (1.0 / area2);
      final d = -n.dot(pa);
      // 手背正面区域（用户俯视最显眼的伸肌肌腱、掌指骨节与腕骨区域）赋予 5× QEM 权重，
      // 防止减面器把微弱起伏的手背细节优先坍缩掉
      final cy = (pa.y + pb.y + pc.y) / 3.0;
      final cz = (pa.z + pb.z + pc.z) / 3.0;
      final dorsalWeight = (n.z > 0.25 && cy > -0.6 && cy < 4.5 && cz > 0.45)
          ? 5.5
          : (n.z > 0.25 ? 2.0 : 1.0);
      final w = area2 * 0.5 * dorsalWeight;
      vQuad[a].addPlane(n.x, n.y, n.z, d, w);
      vQuad[b].addPlane(n.x, n.y, n.z, d, w);
      vQuad[c].addPlane(n.x, n.y, n.z, d, w);
    }

    for (final e in [edgeKey(a, b), edgeKey(b, c), edgeKey(c, a)]) {
      edgeCount[e] = (edgeCount[e] ?? 0) + 1;
    }
  }

  // 对边界边施加高权重垂直惩罚平面，锁住手腕底部轮廓不坍缩变形
  final vBoundary = Uint8List(nVerts);
  for (var t = 0; t < nTris; t++) {
    final tri = triVerts[t];
    final pa = vPos[tri[0]], pb = vPos[tri[1]], pc = vPos[tri[2]];
    final fn = (pb - pa).cross(pc - pa).normalized();
    final pairs = [
      (tri[0], tri[1]),
      (tri[1], tri[2]),
      (tri[2], tri[0]),
    ];
    for (final (u, v) in pairs) {
      if (edgeCount[edgeKey(u, v)] == 1) {
        vBoundary[u] = 1;
        vBoundary[v] = 1;
        final ev = (vPos[v] - vPos[u]).normalized();
        final bn = ev.cross(fn).normalized();
        final bd = -bn.dot(vPos[u]);
        vQuad[u].addPlane(bn.x, bn.y, bn.z, bd, 50.0);
        vQuad[v].addPlane(bn.x, bn.y, bn.z, bd, 50.0);
      }
    }
  }

  _CollapseCandidate? evaluateEdge(int u, int v) {
    final pu = vPos[u], pv = vPos[v];
    final q = _Quadric.sum(vQuad[u], vQuad[v]);
    final edgeLen = (pv - pu).len;

    // 候选坍缩位置：最优解（若落在合理范围内）vs 端点 u / v / 中点
    var bestPos = (pu + pv) * 0.5;
    var bestCost = q.eval(bestPos.x, bestPos.y, bestPos.z);
    var bestT = 0.5;

    final opt = q.solveOptimal();
    if (opt != null) {
      final mid = (pu + pv) * 0.5;
      if ((opt - mid).len <= edgeLen * 1.15) {
        final cOpt = q.eval(opt.x, opt.y, opt.z);
        if (cOpt < bestCost) {
          bestCost = cOpt;
          bestPos = opt;
          final denom = (pv - pu).dot(pv - pu);
          bestT = denom > 1e-10
              ? ((opt - pu).dot(pv - pu) / denom).clamp(0.0, 1.0)
              : 0.5;
        }
      }
    }

    final cu = q.eval(pu.x, pu.y, pu.z);
    if (cu < bestCost) {
      bestCost = cu;
      bestPos = _Vec3(pu.x, pu.y, pu.z);
      bestT = 0.0;
    }
    final cv = q.eval(pv.x, pv.y, pv.z);
    if (cv < bestCost) {
      bestCost = cv;
      bestPos = _Vec3(pv.x, pv.y, pv.z);
      bestT = 1.0;
    }

    // 轻度抑制长边和跨关节边界边坍缩，保持指节拓扑均匀、弯曲平滑
    var penalty = edgeLen * edgeLen * 1e-5;
    if (vBoundary[u] == 1 || vBoundary[v] == 1) penalty += 1e-2;
    if (vJidx[u][0] != vJidx[v][0]) penalty += 1e-4;

    return _CollapseCandidate(
        u, v, vVer[u], vVer[v], bestPos, bestCost + penalty, bestT);
  }

  final heap = _MinHeap();
  for (final k in edgeCount.keys) {
    final u = k >> 20;
    final v = k & 0xFFFFF;
    final cand = evaluateEdge(u, v);
    if (cand != null) heap.push(cand);
  }

  bool wouldFlipNormal(int u, int v, _Vec3 newPos) {
    for (final vi in [u, v]) {
      for (final ti in vTris[vi]) {
        if (triAlive[ti] == 0) continue;
        final tri = triVerts[ti];
        if ((tri[0] == u || tri[1] == u || tri[2] == u) &&
            (tri[0] == v || tri[1] == v || tri[2] == v)) {
          continue; // 将被移除的共享面
        }
        final p0 = vPos[tri[0]], p1 = vPos[tri[1]], p2 = vPos[tri[2]];
        final oldN = (p1 - p0).cross(p2 - p0);
        final oldL = oldN.len;
        if (oldL < 1e-10) continue;
        final np0 = tri[0] == vi ? newPos : p0;
        final np1 = tri[1] == vi ? newPos : p1;
        final np2 = tri[2] == vi ? newPos : p2;
        final newN = (np1 - np0).cross(np2 - np0);
        final newL = newN.len;
        if (newL < 1e-10) return true;
        if (oldN.dot(newN) < 0.25 * oldL * newL) return true;
      }
    }
    return false;
  }

  var aliveTris = nTris;
  while (aliveTris > targetTris && heap.isNotEmpty) {
    final c = heap.pop();
    final u = c.u, v = c.v;
    if (vAlive[u] == 0 || vAlive[v] == 0) continue;
    if (vVer[u] != c.uVer || vVer[v] != c.vVer) continue;
    if (vBoundary[u] == 1 && vBoundary[v] == 0) continue;
    if (wouldFlipNormal(u, v, c.pos)) continue;

    // 坍缩 v -> u
    vPos[u] = c.pos;
    vUv[u][0] = vUv[u][0] * (1.0 - c.t) + vUv[v][0] * c.t;
    vUv[u][1] = vUv[u][1] * (1.0 - c.t) + vUv[v][1] * c.t;
    vQuad[u].add(vQuad[v]);
    final blended =
        _blendSkinWeights(vJidx[u], vJwgt[u], vJidx[v], vJwgt[v], c.t);
    for (var k = 0; k < 4; k++) {
      vJidx[u][k] = blended[k].$1;
      vJwgt[u][k] = blended[k].$2;
    }
    if (vBoundary[v] == 1) vBoundary[u] = 1;
    vAlive[v] = 0;
    vVer[u]++;

    // 更新涉及 v 的所有三角形
    final affected = vTris[v].toList();
    for (final ti in affected) {
      if (triAlive[ti] == 0) continue;
      final tri = triVerts[ti];
      final hasU = tri[0] == u || tri[1] == u || tri[2] == u;
      if (hasU) {
        triAlive[ti] = 0;
        aliveTris--;
        vTris[tri[0]].remove(ti);
        vTris[tri[1]].remove(ti);
        vTris[tri[2]].remove(ti);
      } else {
        for (var k = 0; k < 3; k++) {
          if (tri[k] == v) tri[k] = u;
        }
        vTris[u].add(ti);
      }
    }
    vTris[v].clear();

    // 重新评估 u 的所有邻边
    final neighbors = HashSet<int>();
    for (final ti in vTris[u]) {
      if (triAlive[ti] == 0) continue;
      for (final x in triVerts[ti]) {
        if (x != u && vAlive[x] == 1) neighbors.add(x);
      }
    }
    for (final nb in neighbors) {
      final cand = evaluateEdge(u, nb);
      if (cand != null) heap.push(cand);
    }
  }

  // 紧凑重建顶点与三角形表
  final remap = Int32List(nVerts)..fillRange(0, nVerts, -1);
  final outPos = <_Vec3>[];
  final outUv = <List<double>>[];
  final outJidx = <List<int>>[];
  final outJwgt = <List<double>>[];
  final outTris = <List<int>>[];

  int mapVert(int oldIdx) {
    var r = remap[oldIdx];
    if (r < 0) {
      r = outPos.length;
      remap[oldIdx] = r;
      outPos.add(vPos[oldIdx]);
      outUv.add(vUv[oldIdx]);
      outJidx.add(vJidx[oldIdx]);
      outJwgt.add(vJwgt[oldIdx]);
    }
    return r;
  }

  for (var t = 0; t < nTris; t++) {
    if (triAlive[t] == 0) continue;
    final tri = triVerts[t];
    final a = tri[0], b = tri[1], c = tri[2];
    if (a == b || b == c || c == a) continue;
    outTris.add([mapVert(a), mapVert(b), mapVert(c)]);
  }

  return _SkinMesh(outPos, outUv, outJidx, outJwgt, outTris);
}

List<_Vec3> _computeSmoothNormals(List<_Vec3> pos, List<List<int>> tris) {
  final nrm = List<_Vec3>.generate(pos.length, (_) => _Vec3(0, 0, 0));
  for (final t in tris) {
    final p0 = pos[t[0]], p1 = pos[t[1]], p2 = pos[t[2]];
    final fn = (p1 - p0).cross(p2 - p0); // 面积加权法线，效果更平滑自然
    nrm[t[0]] = nrm[t[0]] + fn;
    nrm[t[1]] = nrm[t[1]] + fn;
    nrm[t[2]] = nrm[t[2]] + fn;
  }
  for (var i = 0; i < nrm.length; i++) {
    nrm[i] = nrm[i].normalized();
  }
  return nrm;
}

Uint8List _buildGlb({
  required List<_Vec3> pos,
  required List<_Vec3> nrm,
  required List<List<int>> jidx,
  required List<List<double>> jwgt,
  required List<List<int>> tris,
  required List<_Vec3> wirePos,
  required List<_Vec3> wireNrm,
  required List<List<int>> wireJidx,
  required List<List<double>> wireJwgt,
  required List<List<int>> wireTris,
  required List<_Vec3> jointWorldPos,
}) {
  final bCount = jointWorldPos.length;

  final bin = BytesBuilder();
  final bufferViews = <Map<String, dynamic>>[];
  final accessors = <Map<String, dynamic>>[];

  int align4() {
    while (bin.length % 4 != 0) {
      bin.addByte(0);
    }
    return bin.length;
  }

  int addFloatBuffer(Float32List data, String type, int count,
      {int? target, List<double>? minVal, List<double>? maxVal}) {
    final off = align4();
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    bin.add(bytes);
    final bvIdx = bufferViews.length;
    final bv = <String, dynamic>{
      'buffer': 0,
      'byteOffset': off,
      'byteLength': bytes.length,
    };
    if (target != null) bv['target'] = target;
    bufferViews.add(bv);

    final accIdx = accessors.length;
    final acc = <String, dynamic>{
      'bufferView': bvIdx,
      'componentType': 5126, // FLOAT
      'count': count,
      'type': type,
    };
    if (minVal != null) acc['min'] = minVal;
    if (maxVal != null) acc['max'] = maxVal;
    accessors.add(acc);
    return accIdx;
  }

  Map<String, dynamic> packMeshPrimitive(
    List<_Vec3> mPos,
    List<_Vec3> mNrm,
    List<List<int>> mJidx,
    List<List<double>> mJwgt,
    List<List<int>> mTris,
  ) {
    final vCount = mPos.length;
    final iCount = mTris.length * 3;

    final posData = Float32List(vCount * 3);
    final minP = [1e9, 1e9, 1e9];
    final maxP = [-1e9, -1e9, -1e9];
    for (var i = 0; i < vCount; i++) {
      final p = mPos[i];
      posData[i * 3 + 0] = p.x;
      posData[i * 3 + 1] = p.y;
      posData[i * 3 + 2] = p.z;
      if (p.x < minP[0]) minP[0] = p.x;
      if (p.y < minP[1]) minP[1] = p.y;
      if (p.z < minP[2]) minP[2] = p.z;
      if (p.x > maxP[0]) maxP[0] = p.x;
      if (p.y > maxP[1]) maxP[1] = p.y;
      if (p.z > maxP[2]) maxP[2] = p.z;
    }
    final posAcc = addFloatBuffer(posData, 'VEC3', vCount,
        target: 34962, minVal: minP, maxVal: maxP);

    final nrmData = Float32List(vCount * 3);
    for (var i = 0; i < vCount; i++) {
      nrmData[i * 3 + 0] = mNrm[i].x;
      nrmData[i * 3 + 1] = mNrm[i].y;
      nrmData[i * 3 + 2] = mNrm[i].z;
    }
    final nrmAcc = addFloatBuffer(nrmData, 'VEC3', vCount, target: 34962);

    final jOff = align4();
    final jBytes = Uint8List(vCount * 4);
    for (var i = 0; i < vCount; i++) {
      for (var k = 0; k < 4; k++) {
        jBytes[i * 4 + k] = mJidx[i][k];
      }
    }
    bin.add(jBytes);
    final jBv = bufferViews.length;
    bufferViews.add({
      'buffer': 0,
      'byteOffset': jOff,
      'byteLength': jBytes.length,
      'target': 34962,
    });
    final jAcc = accessors.length;
    accessors.add({
      'bufferView': jBv,
      'componentType': 5121,
      'count': vCount,
      'type': 'VEC4',
    });

    final wData = Float32List(vCount * 4);
    for (var i = 0; i < vCount; i++) {
      for (var k = 0; k < 4; k++) {
        wData[i * 4 + k] = mJwgt[i][k];
      }
    }
    final wAcc = addFloatBuffer(wData, 'VEC4', vCount, target: 34962);

    final idxOff = align4();
    final idxData = Uint16List(iCount);
    for (var t = 0; t < mTris.length; t++) {
      idxData[t * 3 + 0] = mTris[t][0];
      idxData[t * 3 + 1] = mTris[t][1];
      idxData[t * 3 + 2] = mTris[t][2];
    }
    final idxBytes = idxData.buffer
        .asUint8List(idxData.offsetInBytes, idxData.lengthInBytes);
    bin.add(idxBytes);
    final idxBv = bufferViews.length;
    bufferViews.add({
      'buffer': 0,
      'byteOffset': idxOff,
      'byteLength': idxBytes.length,
      'target': 34963,
    });
    final idxAcc = accessors.length;
    accessors.add({
      'bufferView': idxBv,
      'componentType': 5123,
      'count': iCount,
      'type': 'SCALAR',
    });

    return {
      'attributes': {
        'POSITION': posAcc,
        'NORMAL': nrmAcc,
        'JOINTS_0': jAcc,
        'WEIGHTS_0': wAcc,
      },
      'indices': idxAcc,
    };
  }

  final skinPrim = packMeshPrimitive(pos, nrm, jidx, jwgt, tris);
  final wirePrim =
      packMeshPrimitive(wirePos, wireNrm, wireJidx, wireJwgt, wireTris);

  final ibmData = Float32List(bCount * 16);
  for (var b = 0; b < bCount; b++) {
    final o = b * 16;
    ibmData[o + 0] = 1.0;
    ibmData[o + 5] = 1.0;
    ibmData[o + 10] = 1.0;
    ibmData[o + 15] = 1.0;
    ibmData[o + 12] = -jointWorldPos[b].x;
    ibmData[o + 13] = -jointWorldPos[b].y;
    ibmData[o + 14] = -jointWorldPos[b].z;
  }
  final ibmAcc = addFloatBuffer(ibmData, 'MAT4', bCount);
  align4();
  final binBytes = bin.toBytes();

  final childrenOf = List<List<int>>.generate(bCount, (_) => <int>[]);
  for (var b = 1; b < bCount; b++) {
    childrenOf[_kCanonicalParents[b]].add(b);
  }
  final nodes = <Map<String, dynamic>>[];
  for (var b = 0; b < bCount; b++) {
    final par = _kCanonicalParents[b];
    final local =
        par < 0 ? jointWorldPos[b] : (jointWorldPos[b] - jointWorldPos[par]);
    final node = <String, dynamic>{
      'name': _kCanonicalNames[b],
      'translation': [local.x, local.y, local.z],
    };
    if (childrenOf[b].isNotEmpty) {
      node['children'] = childrenOf[b];
    }
    nodes.add(node);
  }
  final skinNodeIdx = nodes.length;
  nodes.add({'name': 'HandMesh', 'mesh': 0, 'skin': 0});
  final wireNodeIdx = nodes.length;
  nodes.add({'name': 'HandWireframeMesh', 'mesh': 1, 'skin': 0});

  final gltf = <String, dynamic>{
    'asset': {
      'version': '2.0',
      'generator':
          'SEEPIANO Blender Studio Human Base Meshes (CC0) Dual-LOD Hand Converter',
    },
    'scene': 0,
    'scenes': [
      {
        'nodes': [0, skinNodeIdx, wireNodeIdx],
      }
    ],
    'nodes': nodes,
    'skins': [
      {
        'name': 'PianoHandArmature',
        'joints': List<int>.generate(bCount, (i) => i),
        'inverseBindMatrices': ibmAcc,
        'skeleton': 0,
      }
    ],
    'meshes': [
      {
        'name': 'MaleHandCC0',
        'primitives': [skinPrim],
      },
      {
        'name': 'MaleHandWireframeCC0',
        'primitives': [wirePrim],
      },
    ],
    'accessors': accessors,
    'bufferViews': bufferViews,
    'buffers': [
      {'byteLength': binBytes.length}
    ],
  };

  final jsonBytes = utf8.encode(jsonEncode(gltf)).toList();
  while (jsonBytes.length % 4 != 0) {
    jsonBytes.add(0x20);
  }

  final totalLen = 12 + 8 + jsonBytes.length + 8 + binBytes.length;
  final out = BytesBuilder();
  final hdr = ByteData(12)
    ..setUint32(0, 0x46546C67, Endian.little) // 'glTF'
    ..setUint32(4, 2, Endian.little)
    ..setUint32(8, totalLen, Endian.little);
  out.add(hdr.buffer.asUint8List());

  final c0 = ByteData(8)
    ..setUint32(0, jsonBytes.length, Endian.little)
    ..setUint32(4, 0x4E4F534A, Endian.little); // 'JSON'
  out.add(c0.buffer.asUint8List());
  out.add(jsonBytes);

  final c1 = ByteData(8)
    ..setUint32(0, binBytes.length, Endian.little)
    ..setUint32(4, 0x004E4942, Endian.little); // 'BIN\0'
  out.add(c1.buffer.asUint8List());
  out.add(binBytes);

  return out.toBytes();
}

void main(List<String> args) {
  final srcPath = args.isNotEmpty
      ? args[0]
      : r'D:\tools\_ref\hand_candidates\blender_studio_hand.glb';
  final outPath = args.length > 1 ? args[1] : r'assets\models\hand_default.glb';
  final targetTris = args.length > 2 ? int.parse(args[2]) : 4200;

  final bytes = File(srcPath).readAsBytesSync();
  final bd = ByteData.sublistView(bytes);
  final jsonLen = bd.getUint32(12, Endian.little);
  final j = jsonDecode(utf8.decode(bytes.sublist(20, 20 + jsonLen)))
      as Map<String, dynamic>;
  final binOff = 20 + jsonLen;
  final binLen = bd.getUint32(binOff, Endian.little);
  final bin = bytes.sublist(binOff + 8, binOff + 8 + binLen);
  final bdb = ByteData.sublistView(bin);
  final bvs = j['bufferViews'] as List;
  final accs = j['accessors'] as List;

  Float32List readFloat(int idx, int comps) {
    final acc = accs[idx] as Map<String, dynamic>;
    final bv = bvs[acc['bufferView'] as int] as Map<String, dynamic>;
    final off =
        (bv['byteOffset'] as int? ?? 0) + (acc['byteOffset'] as int? ?? 0);
    final stride = bv['byteStride'] as int? ?? (comps * 4);
    final count = acc['count'] as int;
    final out = Float32List(count * comps);
    for (var i = 0; i < count; i++) {
      final o = off + i * stride;
      for (var c = 0; c < comps; c++) {
        out[i * comps + c] = bdb.getFloat32(o + c * 4, Endian.little);
      }
    }
    return out;
  }

  Uint8List readU8(int idx, int comps) {
    final acc = accs[idx] as Map<String, dynamic>;
    final bv = bvs[acc['bufferView'] as int] as Map<String, dynamic>;
    final off =
        (bv['byteOffset'] as int? ?? 0) + (acc['byteOffset'] as int? ?? 0);
    final stride = bv['byteStride'] as int? ?? comps;
    final count = acc['count'] as int;
    final out = Uint8List(count * comps);
    for (var i = 0; i < count; i++) {
      final o = off + i * stride;
      for (var c = 0; c < comps; c++) {
        out[i * comps + c] = bdb.getUint8(o + c);
      }
    }
    return out;
  }

  Uint32List readIndices(int idx) {
    final acc = accs[idx] as Map<String, dynamic>;
    final bv = bvs[acc['bufferView'] as int] as Map<String, dynamic>;
    final off =
        (bv['byteOffset'] as int? ?? 0) + (acc['byteOffset'] as int? ?? 0);
    final count = acc['count'] as int;
    final ct = acc['componentType'] as int;
    final out = Uint32List(count);
    for (var i = 0; i < count; i++) {
      if (ct == 5121) {
        out[i] = bdb.getUint8(off + i);
      } else if (ct == 5123) {
        out[i] = bdb.getUint16(off + i * 2, Endian.little);
      } else {
        out[i] = bdb.getUint32(off + i * 4, Endian.little);
      }
    }
    return out;
  }

  final nodes = j['nodes'] as List;
  final skin = j['skins'][0] as Map<String, dynamic>;
  final jNodes = (skin['joints'] as List).cast<int>();
  final ibms = readFloat(skin['inverseBindMatrices'] as int, 16);

  // 源骨骼索引 -> 规范 16 骨索引
  final srcToCanon = List<int>.filled(jNodes.length, 0);
  final srcWorldPos = <String, _Vec3>{};
  for (var k = 0; k < jNodes.length; k++) {
    final name = (nodes[jNodes[k]]['name'] as String).toLowerCase();
    final o = k * 16;
    final m00 = ibms[o + 0], m10 = ibms[o + 1], m20 = ibms[o + 2];
    final m01 = ibms[o + 4], m11 = ibms[o + 5], m21 = ibms[o + 6];
    final m02 = ibms[o + 8], m12 = ibms[o + 9], m22 = ibms[o + 10];
    final tx = ibms[o + 12], ty = ibms[o + 13], tz = ibms[o + 14];
    final p = _Vec3(
      -(m00 * tx + m10 * ty + m20 * tz),
      -(m01 * tx + m11 * ty + m21 * tz),
      -(m02 * tx + m12 * ty + m22 * tz),
    );
    srcWorldPos[name] = p;

    if (name == 'forearm' || name == 'hand') {
      srcToCanon[k] = 0;
    } else {
      final idx = _kCanonicalNames.indexWhere((cn) => cn.toLowerCase() == name);
      if (idx < 0) throw StateError('Unmapped bone: $name');
      srcToCanon[k] = idx;
    }
  }

  // 构建规范右手钢琴坐标系（源网格为左手且掌朝 +Z，反转 Z 转为标准右手、手背朝 +Z、手掌朝 -Z）
  final wrist0 = srcWorldPos['hand']!;
  final mid3 = srcWorldPos['middle_03']!;
  final idx1 = srcWorldPos['index_01']!;
  final pnk1 = srcWorldPos['pinky_01']!;

  final axisY = (mid3 - wrist0).normalized();
  final rawX = pnk1 - idx1;
  final axisX = (rawX - axisY * rawX.dot(axisY)).normalized();
  final axisZ = axisX.cross(axisY).normalized(); // 原始手掌朝向，取负即为手背 +Z

  // 真实成年男性钢琴手缩放：食指到小指掌指关节心距 = 2.52 白键（总掌宽 ~3.3 白键，中指全长 ~6.75 白键）
  final knuckleSpan = (pnk1 - idx1).len;
  final scale = 2.52 / knuckleSpan;

  _Vec3 toCanonical(_Vec3 p) {
    final d = p - wrist0;
    return _Vec3(
      d.dot(axisX) * scale,
      d.dot(axisY) * scale,
      -d.dot(axisZ) * scale, // 翻转 Z：左手(掌+Z) -> 标准右手(背+Z, 掌-Z)
    );
  }

  final canonJointPos = List<_Vec3>.generate(16, (slot) {
    final key = slot == 0 ? 'hand' : _kCanonicalNames[slot].toLowerCase();
    return toCanonical(srcWorldPos[key]!);
  });
  // 将手整体对齐到钢琴键高度：中指 MCP 约在 Z = 0.92，放松时指尖悬停在 Z ≈ 0.35..0.55，击键下压刚好贴齐 Z = 0 零视差面
  final zShift = 0.92 - canonJointPos[7].z;
  for (var slot = 0; slot < 16; slot++) {
    canonJointPos[slot] = _Vec3(
      canonJointPos[slot].x,
      canonJointPos[slot].y,
      canonJointPos[slot].z + zShift,
    );
  }

  final prim = j['meshes'][0]['primitives'][0] as Map<String, dynamic>;
  final attrs = prim['attributes'] as Map<String, dynamic>;
  final rawPos = readFloat(attrs['POSITION'] as int, 3);
  final rawJ = readU8(attrs['JOINTS_0'] as int, 4);
  final rawW = readFloat(attrs['WEIGHTS_0'] as int, 4);
  final rawIdx = readIndices(prim['indices'] as int);
  final rawVertCount = rawPos.length ~/ 3;

  // 变换全部顶点 + 裁切手腕下方前臂（保留手腕尺骨突 y >= -0.82 wk）
  const cropMinY = -0.82;
  final vertMap = Int32List(rawVertCount)..fillRange(0, rawVertCount, -1);
  final cropPos = <_Vec3>[];
  final cropJidx = <List<int>>[];
  final cropJwgt = <List<double>>[];

  // 轻微预收拢自然钢琴手静息姿：Blender 原始 T-pose 小指外八略宽，用精确 LBS 预旋 +0.18 rad (~10°) 收回自然位，
  // 避免演奏常规五指音型时小指根部过度内收拉扯蒙皮
  const preSplay = <int, double>{
    13: 0.18, // Pinky_01 向内（-X）微收 10°
    1: -0.06, // Thumb_01 向内（+X）微收 3.5°
  };
  final prePivot = List<_Vec3>.generate(16, (i) => canonJointPos[i]);
  _Vec3 applyPreSplay(int bone, _Vec3 p) {
    // 沿骨骼父链找到所属预旋根（Pinky 13..15 -> 13，Thumb 1..3 -> 1）
    int root = -1;
    if (bone >= 13 && bone <= 15) root = 13;
    if (bone >= 1 && bone <= 3) root = 1;
    final ang = preSplay[root];
    if (ang == null) return p;
    final piv = prePivot[root];
    final dx = p.x - piv.x, dy = p.y - piv.y;
    final c = math.cos(ang), s = math.sin(ang);
    return _Vec3(piv.x + c * dx - s * dy, piv.y + s * dx + c * dy, p.z);
  }

  for (var slot = 0; slot < 16; slot++) {
    canonJointPos[slot] = applyPreSplay(slot, prePivot[slot]);
  }

  for (var i = 0; i < rawVertCount; i++) {
    final p0 =
        toCanonical(_Vec3(rawPos[i * 3], rawPos[i * 3 + 1], rawPos[i * 3 + 2]));
    p0.z += zShift;
    if (p0.y < cropMinY) continue;

    // 合并源骨骼权重到规范 16 骨（forearm & hand 合并到 Wrist=0）
    final wMap = <int, double>{};
    for (var k = 0; k < 4; k++) {
      final w = rawW[i * 4 + k];
      if (w <= 1e-6) continue;
      final cb = srcToCanon[rawJ[i * 4 + k]];
      wMap[cb] = (wMap[cb] ?? 0.0) + w;
    }
    final entries = wMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = entries.take(4).toList();
    final sum = top.fold<double>(0.0, (s, e) => s + e.value);
    final ji = List<int>.filled(4, 0);
    final jw = List<double>.filled(4, 0.0);
    for (var k = 0; k < top.length; k++) {
      ji[k] = top[k].key;
      jw[k] = sum > 1e-6 ? top[k].value / sum : (k == 0 ? 1.0 : 0.0);
    }
    if (top.isEmpty) jw[0] = 1.0;

    // 用 LBS 施加静息微收拢预姿，保持关节蒙皮零折痕
    var px = 0.0, py = 0.0, pz = 0.0;
    for (var k = 0; k < 4; k++) {
      if (jw[k] <= 1e-6) continue;
      final tp = applyPreSplay(ji[k], p0);
      px += tp.x * jw[k];
      py += tp.y * jw[k];
      pz += tp.z * jw[k];
    }

    vertMap[i] = cropPos.length;
    cropPos.add(_Vec3(px, py, pz));
    cropJidx.add(ji);
    cropJwgt.add(jw);
  }

  // 构建裁切后的三角形（因为翻转了 Z 轴，同步反转绕序 (a,b,c) -> (a,c,b) 保持外法线 CCW）
  final cropTris = <List<int>>[];
  for (var t = 0; t < rawIdx.length; t += 3) {
    final a = vertMap[rawIdx[t]];
    final b = vertMap[rawIdx[t + 1]];
    final c = vertMap[rawIdx[t + 2]];
    if (a >= 0 && b >= 0 && c >= 0) {
      cropTris.add([a, c, b]);
    }
  }

  // 测量 5 根指尖的真实网格尖端位置（在减面前用全精度网格测量，精度最高！）
  // 每个手指取绑定到其 distal 骨（slot = 3, 6, 9, 12, 15）且沿该指末端方向最靠前的指腹顶点群质心
  final fingerTips = List<_Vec3>.filled(6, _Vec3(0, 0, 0));
  for (var f = 1; f <= 5; f++) {
    final distSlot =
        3 * f; // 3=Thumb_03, 6=Index_03, 9=Middle_03, 12=Ring_03, 15=Pinky_03
    final prevSlot = distSlot - 1;
    final pDist = canonJointPos[distSlot];
    final dir = (pDist - canonJointPos[prevSlot]).normalized();
    final cands = <(double, _Vec3)>[];
    for (var i = 0; i < cropPos.length; i++) {
      // 检查是否主要由 distSlot 驱动
      var wDist = 0.0;
      for (var k = 0; k < 4; k++) {
        if (cropJidx[i][k] == distSlot) wDist += cropJwgt[i][k];
      }
      if (wDist < 0.65) continue;
      final proj = (cropPos[i] - pDist).dot(dir);
      cands.add((proj, cropPos[i]));
    }
    cands.sort((a, b) => b.$1.compareTo(a.$1));
    // 取最前端 8% 顶点质心（指腹触键接触点略偏下一点）
    final takeN = math.max(8, (cands.length * 0.08).round());
    var sx = 0.0, sy = 0.0, sz = 0.0;
    for (var k = 0; k < takeN; k++) {
      sx += cands[k].$2.x;
      sy += cands[k].$2.y;
      sz += cands[k].$2.z;
    }
    fingerTips[f] = _Vec3(sx / takeN, sy / takeN, sz / takeN);
  }

  // 4) 高精度原网格上的真实手背解剖浮雕精修（在 QEM 减面前执行，让减面器完整保真手背细节）：
  //    - 4 条伸肌肌腱（从腕心放射至食/中/无名/小指 MCP 骨节）+ 肌腱间微浅凹槽
  //    - 拇长伸肌腱（解剖学鼻烟壶侧肌腱）
  //    - 尺骨茎突（小指侧手腕骨突）+ 4 个 MCP 掌指骨节轻度骨感隆起
  //    - 指背 PIP/DIP 关节皮肤细褶
  final preNormals = _computeSmoothNormals(cropPos, cropTris);
  final carpalOrigin = _Vec3(0.05, 0.35, canonJointPos[0].z + 0.55);
  final mcpSlots = <int>[4, 7, 10, 13]; // Index, Middle, Ring, Pinky MCP
  final thumbBase = _Vec3(-0.35, 0.45, canonJointPos[0].z + 0.52);
  final thumbMid = canonJointPos[2]; // Thumb_02
  final ulnaPos = _Vec3(1.18, -0.08, canonJointPos[0].z + 0.50);

  double distToSeg2D(
      double px, double py, double ax, double ay, double bx, double by) {
    final abx = bx - ax, aby = by - ay;
    final len2 = abx * abx + aby * aby;
    final t = len2 > 1e-8
        ? (((px - ax) * abx + (py - ay) * aby) / len2).clamp(0.0, 1.0)
        : 0.0;
    final dx = px - (ax + abx * t);
    final dy = py - (ay + aby * t);
    return math.sqrt(dx * dx + dy * dy);
  }

  double segParam2D(
      double px, double py, double ax, double ay, double bx, double by) {
    final abx = bx - ax, aby = by - ay;
    final len2 = abx * abx + aby * aby;
    return len2 > 1e-8
        ? (((px - ax) * abx + (py - ay) * aby) / len2).clamp(0.0, 1.0)
        : 0.0;
  }

  for (var i = 0; i < cropPos.length; i++) {
    final p = cropPos[i];
    final n = preNormals[i];
    if (n.z <= 0.15) continue; // 仅雕塑手背与指背可见面，不改动掌心
    final dorsalMask = ((n.z - 0.15) / 0.55).clamp(0.0, 1.0);
    var disp = 0.0;

    // A) 4 条手背伸肌肌腱（含两侧微凹沟，形成真实的腱索立体感）
    if (p.y > 0.15 && p.y < 3.65 && p.x > -1.35 && p.x < 1.95) {
      var minD = 1e9;
      for (final slot in mcpSlots) {
        final mcp = canonJointPos[slot];
        final t =
            segParam2D(p.x, p.y, carpalOrigin.x, carpalOrigin.y, mcp.x, mcp.y);
        if (t <= 0.05 || t >= 0.96) continue;
        final d =
            distToSeg2D(p.x, p.y, carpalOrigin.x, carpalOrigin.y, mcp.x, mcp.y);
        if (d < minD) minD = d;
        // 肌腱在手背中段最清晰，接近腕部与指根平滑淡入淡出
        final env = math.sin(math.pi * ((t - 0.05) / 0.91)).clamp(0.0, 1.0);
        // 墨西哥帽剖面：中心微隆起 (+0.072 wk)，紧邻两侧微凹陷 (-0.022 wk)
        final ridge = math.exp(-(d * d) / (2 * 0.125 * 0.125));
        final groove = math.exp(-math.pow(d - 0.23, 2) / (2 * 0.10 * 0.10));
        disp += env * (0.072 * ridge - 0.020 * groove);
      }
      // 掌骨间微浅生理凹窝（手背中央偏上更有真实骨感）
      if (minD > 0.28 && p.y > 1.2 && p.y < 3.1) {
        final valley = ((minD - 0.28) / 0.35).clamp(0.0, 1.0);
        disp -= 0.022 * valley;
      }
    }

    // B) 拇长伸肌腱（连接腕侧到拇指背侧）
    {
      final t = segParam2D(
          p.x, p.y, thumbBase.x, thumbBase.y, thumbMid.x, thumbMid.y);
      if (t > 0.08 && t < 0.92) {
        final d = distToSeg2D(
            p.x, p.y, thumbBase.x, thumbBase.y, thumbMid.x, thumbMid.y);
        final env = math.sin(math.pi * ((t - 0.08) / 0.84)).clamp(0.0, 1.0);
        disp += env * 0.058 * math.exp(-(d * d) / (2 * 0.13 * 0.13));
      }
    }

    // C) 4 个 MCP 掌指骨节硬朗微突 + 腕部小指侧尺骨茎突
    for (final slot in mcpSlots) {
      final j = canonJointPos[slot];
      final dx = p.x - j.x, dy = p.y - j.y;
      final d2 = dx * dx + dy * dy;
      disp += 0.068 * math.exp(-d2 / (2 * 0.26 * 0.26));
    }
    {
      final dx = p.x - ulnaPos.x, dy = p.y - ulnaPos.y;
      final d2 = dx * dx + dy * dy;
      disp += 0.075 * math.exp(-d2 / (2 * 0.32 * 0.32));
    }

    // D) 指背 PIP / DIP 关节骨节微隆起与细腻关节横纹
    for (var f = 2; f <= 5; f++) {
      final pip = canonJointPos[1 + (f - 1) * 3 + 1];
      final dip = canonJointPos[1 + (f - 1) * 3 + 2];
      for (final (jp, amp, rad) in [(pip, 0.042, 0.18), (dip, 0.026, 0.14)]) {
        final dx = p.x - jp.x, dy = p.y - jp.y;
        final d2 = dx * dx + dy * dy;
        final env = math.exp(-d2 / (2 * rad * rad));
        // 中心略鼓 + 微细横向关节纹理（cos 波）
        final crease = 0.65 + 0.35 * math.cos(dy * 26.0);
        disp += amp * env * crease;
      }
    }

    if (disp.abs() > 1e-6) {
      final amt = disp * dorsalMask;
      cropPos[i] = _Vec3(
          p.x + n.x * amt * 0.35, p.y + n.y * amt * 0.35, p.z + n.z * amt);
    }
  }

  // 5) 剔除俯视视角下永远不可见的纯掌心底面（节省 ~35-40% 顶点/三角面与蒙皮开销）：
  //    仅剔除面法线强烈朝下（fn.z < -0.48）且 3 个顶点法线均朝下（n.z < -0.42）的纯掌底/腕底三角面；
  //    保留全部侧面轮廓（含卷向掌侧 28° 的安全包边）及指尖区，确保手腕滚转或手指下压时绝不露边穿帮！
  final dorsalTris = <List<int>>[];
  final usedVert = Uint8List(cropPos.length);
  for (final t in cropTris) {
    final a = t[0], b = t[1], c = t[2];
    final pa = cropPos[a], pb = cropPos[b], pc = cropPos[c];
    final fn = (pb - pa).cross(pc - pa).normalized();
    final isPureUnderside = fn.z < -0.48 &&
        preNormals[a].z < -0.42 &&
        preNormals[b].z < -0.42 &&
        preNormals[c].z < -0.42;
    if (isPureUnderside) continue;
    dorsalTris.add(t);
    usedVert[a] = 1;
    usedVert[b] = 1;
    usedVert[c] = 1;
  }
  final vRemap = Int32List(cropPos.length)..fillRange(0, cropPos.length, -1);
  final keptPos = <_Vec3>[];
  final keptJidx = <List<int>>[];
  final keptJwgt = <List<double>>[];
  for (var i = 0; i < cropPos.length; i++) {
    if (usedVert[i] == 0) continue;
    vRemap[i] = keptPos.length;
    keptPos.add(cropPos[i]);
    keptJidx.add(cropJidx[i]);
    keptJwgt.add(cropJwgt[i]);
  }
  final keptTris = <List<int>>[
    for (final t in dorsalTris) [vRemap[t[0]], vRemap[t[1]], vRemap[t[2]]]
  ];

  // 5b) 计算跟随五指与手背肌腱真实走向的解剖流向坐标 (u, v)：
  //     - 每根手指（含斜角拇指与外展小指）构成从腕部出发的 4 段平滑解剖脊线；
  //     - u 沿各指中轴放射分布（3*f 恰好落在每根手指与手背肌腱正脊，指缝谷底无缝衔接 3*f+1.5）；
  //     - v 为沿骨骼链的累积弧长（每根指节上的等值环自动垂直于该手指自身走向，手背则呈柔和弧形扫过掌骨）！
  final wristAnchorsX = <double>[0.0, -0.78, -0.42, 0.02, 0.44, 0.86];
  final chains = List<List<_Vec3>>.generate(6, (_) => <_Vec3>[]);
  final chainArcs = List<List<double>>.generate(6, (_) => <double>[]);
  for (var f = 1; f <= 5; f++) {
    final b1 = 1 + (f - 1) * 3;
    final pts = <_Vec3>[
      _Vec3(wristAnchorsX[f], -0.95, canonJointPos[0].z),
      canonJointPos[b1],
      canonJointPos[b1 + 1],
      canonJointPos[b1 + 2],
      fingerTips[f],
    ];
    final arcs = <double>[0.0];
    for (var k = 1; k < pts.length; k++) {
      final dx = pts[k].x - pts[k - 1].x;
      final dy = pts[k].y - pts[k - 1].y;
      arcs.add(arcs.last + math.sqrt(dx * dx + dy * dy));
    }
    chains[f] = pts;
    chainArcs[f] = arcs;
  }

  // 每对相邻手指在 MCP 处的横向间距，用来精确标定 u 刻度使相邻手指在指缝正中无缝对接
  final halfStepAtMcp = <double>[0.0, 0.72, 0.56, 0.55, 0.56, 0.58];

  List<double> computeAnatomicalUv(_Vec3 p, List<int> jidx, List<double> jwgt) {
    // 统计各手指骨骼的蒙皮归属权重（手指上直接由骨骼权重锁定到对应指链，手背则按平滑距场融合）
    final boneFingerW = List<double>.filled(6, 0.0);
    var totalFingerBoneW = 0.0;
    for (var k = 0; k < 4; k++) {
      final b = jidx[k];
      final w = jwgt[k];
      if (b >= 1 && b <= 15 && w > 1e-5) {
        final f = 1 + (b - 1) ~/ 3;
        boneFingerW[f] += w;
        totalFingerBoneW += w;
      }
    }

    var sumU = 0.0, sumV = 0.0, sumW = 0.0;
    for (var f = 1; f <= 5; f++) {
      final pts = chains[f];
      final arcs = chainArcs[f];
      // 投影到该手指的 4 段 2D 折线，求最近点、平滑切向、横向偏移 dSide 与弧长 s
      var bestDist2 = 1e18;
      var bestS = 0.0;
      var bestTx = 0.0, bestTy = 1.0;
      var bestSide = 0.0;
      var bestSegT = 0.0;
      for (var seg = 0; seg < pts.length - 1; seg++) {
        final ax = pts[seg].x, ay = pts[seg].y;
        final bx = pts[seg + 1].x, by = pts[seg + 1].y;
        final abx = bx - ax, aby = by - ay;
        final len2 = abx * abx + aby * aby;
        final len = math.sqrt(len2);
        final t = len2 > 1e-8
            ? (((p.x - ax) * abx + (p.y - ay) * aby) / len2).clamp(0.0, 1.0)
            : 0.0;
        final qx = ax + abx * t;
        final qy = ay + aby * t;
        final dx = p.x - qx, dy = p.y - qy;
        final d2 = dx * dx + dy * dy;
        if (d2 < bestDist2) {
          bestDist2 = d2;
          bestS = arcs[seg] + t * len;
          bestTx = abx / (len > 1e-8 ? len : 1.0);
          bestTy = aby / (len > 1e-8 ? len : 1.0);
          // 右手法向 R = (ty, -tx) 指向该手指右侧
          bestSide = dx * bestTy - dy * bestTx;
          bestSegT = (seg + t) / (pts.length - 1);
        }
      }
      // 越靠近腕部间距收窄，让腕部流线自然聚拢并沿掌骨呈扇形散开
      final wristNarrow = 0.62 + 0.38 * (bestSegT / 0.40).clamp(0.0, 1.0);
      final localHalf = halfStepAtMcp[f] * wristNarrow;
      final uF = f * 3.0 + (bestSide / localHalf) * 1.5;
      // 略压低拇指弧长起偏，让手背横环流畅过渡
      final vF = (f == 1 ? (bestS + 0.55) : bestS) * 2.15;

      // 空间平滑权重 + 骨骼归属加权（手指上完全锁定本指走向，手背上 C∞ 顺滑过渡）
      final spatialW = math.exp(-bestDist2 / (2.0 * 0.52 * 0.52));
      final w = totalFingerBoneW > 0.35
          ? (boneFingerW[f] * 12.0 + spatialW * (1.0 - totalFingerBoneW))
          : (spatialW + boneFingerW[f] * 2.5);
      if (w > 1e-8) {
        sumU += uF * w;
        sumV += vF * w;
        sumW += w;
      }
    }
    if (sumW <= 1e-8) return <double>[p.x * 2.5, p.y * 2.5];
    return <double>[sumU / sumW, sumV / sumW];
  }

  final keptUv = List<List<double>>.generate(
    keptPos.length,
    (i) => computeAnatomicalUv(keptPos[i], keptJidx[i], keptJwgt[i]),
  );

  // 对手背区域的 UV 做 3 遍轻度拉普拉斯平滑（消除折线拐角处的微弱折痕，使全息流线如丝绸般顺滑）
  final adj =
      List<HashSet<int>>.generate(keptPos.length, (_) => HashSet<int>());
  for (final t in keptTris) {
    adj[t[0]]
      ..add(t[1])
      ..add(t[2]);
    adj[t[1]]
      ..add(t[0])
      ..add(t[2]);
    adj[t[2]]
      ..add(t[0])
      ..add(t[1]);
  }
  for (var iter = 0; iter < 4; iter++) {
    final nextUv =
        List<List<double>>.generate(keptPos.length, (i) => List.of(keptUv[i]));
    for (var i = 0; i < keptPos.length; i++) {
      final nbs = adj[i];
      if (nbs.isEmpty) continue;
      var su = 0.0, sv = 0.0;
      for (final nb in nbs) {
        su += keptUv[nb][0];
        sv += keptUv[nb][1];
      }
      final inv = 1.0 / nbs.length;
      nextUv[i][0] = keptUv[i][0] * 0.55 + su * inv * 0.45;
      nextUv[i][1] = keptUv[i][1] * 0.55 + sv * inv * 0.45;
    }
    for (var i = 0; i < keptPos.length; i++) {
      keptUv[i] = nextUv[i];
    }
  }

  stdout.writeln(
      'Sculpted & palm-culled mesh: ${keptPos.length} verts (was ${cropPos.length}), ${keptTris.length} tris (was ${cropTris.length})');

  // 运行 QEM 保特征减面：
  //   meshes[0] = 写实皮肤高模 (~5,400 面，肌腱/指甲细腻圆润)
  //   meshes[1] = 全息真三角线框低模 (~540 面，错落有致的有机晶体多边形切面，彻底无死板方格！)
  final sw = Stopwatch()..start();
  final decimated = _decimateQem(
      _SkinMesh(keptPos, keptUv, keptJidx, keptJwgt, keptTris), targetTris);
  final wireTargetTris = args.length > 3 ? int.parse(args[3]) : 540;
  final wireMesh = _decimateQem(decimated, wireTargetTris);
  sw.stop();
  stdout.writeln(
      'Skin mesh: ${decimated.pos.length} verts, ${decimated.tris.length} tris; '
      'Wireframe mesh: ${wireMesh.pos.length} verts, ${wireMesh.tris.length} tris (${sw.elapsedMilliseconds} ms)');

  // 检查外法线朝向（用最高 15% 的手背顶点平均 nz 判断；若为负说明绕序反向，自动翻转全网格绕序）
  var normals = _computeSmoothNormals(decimated.pos, decimated.tris);
  var wireNormals = _computeSmoothNormals(wireMesh.pos, wireMesh.tris);
  var maxZ = -1e9, minZ = 1e9;
  for (final p in decimated.pos) {
    if (p.z > maxZ) maxZ = p.z;
    if (p.z < minZ) minZ = p.z;
  }
  final topThresh = minZ + (maxZ - minZ) * 0.80;
  var topNz = 0.0;
  var topCnt = 0;
  for (var i = 0; i < decimated.pos.length; i++) {
    if (decimated.pos[i].z >= topThresh) {
      topNz += normals[i].z;
      topCnt++;
    }
  }
  var avgTopNz = topCnt > 0 ? topNz / topCnt : 0.0;
  if (avgTopNz < 0) {
    stdout.writeln(
        'Detected inward winding (topNz=${avgTopNz.toStringAsFixed(3)}), flipping triangle winding...');
    for (final t in decimated.tris) {
      final tmp = t[1];
      t[1] = t[2];
      t[2] = tmp;
    }
    for (final t in wireMesh.tris) {
      final tmp = t[1];
      t[1] = t[2];
      t[2] = tmp;
    }
    normals = _computeSmoothNormals(decimated.pos, decimated.tris);
    wireNormals = _computeSmoothNormals(wireMesh.pos, wireMesh.tris);
    avgTopNz = -avgTopNz;
  }
  stdout.writeln(
      'Back-of-hand top-20% avg nz = ${avgTopNz.toStringAsFixed(3)}, Z range=[${minZ.toStringAsFixed(2)}, ${maxZ.toStringAsFixed(2)}]');

  final glbBytes = _buildGlb(
    pos: decimated.pos,
    nrm: normals,
    jidx: decimated.jidx,
    jwgt: decimated.jwgt,
    tris: decimated.tris,
    wirePos: wireMesh.pos,
    wireNrm: wireNormals,
    wireJidx: wireMesh.jidx,
    wireJwgt: wireMesh.jwgt,
    wireTris: wireMesh.tris,
    jointWorldPos: canonJointPos,
  );
  File(outPath)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(glbBytes);
  stdout.writeln('Wrote $outPath (${glbBytes.length} bytes)');

  // 打印精确骨骼常量（可直接粘贴到 lib/render/hand_kinematics.dart）
  String fmtList(List<double> v) =>
      v.map((x) => x.toStringAsFixed(3)).join(', ');

  final restTipX = <double>[0.0, for (var f = 1; f <= 5; f++) fingerTips[f].x];
  final restTipY = <double>[0.0, for (var f = 1; f <= 5; f++) fingerTips[f].y];
  final mcpX = <double>[
    0.0,
    for (var f = 1; f <= 5; f++) canonJointPos[1 + (f - 1) * 3].x
  ];
  final mcpY = <double>[
    0.0,
    for (var f = 1; f <= 5; f++) canonJointPos[1 + (f - 1) * 3].y
  ];
  final mcpZ = <double>[
    0.0,
    for (var f = 1; f <= 5; f++) canonJointPos[1 + (f - 1) * 3].z
  ];

  stdout.writeln('\n=== Copy into lib/render/hand_kinematics.dart ===');
  stdout.writeln(
      'const List<double> _kRestTipX = <double>[${fmtList(restTipX)}];');
  stdout.writeln(
      'const List<double> _kRestTipY = <double>[${fmtList(restTipY)}];');
  stdout.writeln('const List<double> _kMcpX = <double>[${fmtList(mcpX)}];');
  stdout.writeln('const List<double> _kMcpY = <double>[${fmtList(mcpY)}];');
  stdout.writeln('const List<double> _kMcpZ = <double>[${fmtList(mcpZ)}];');

  for (final axis in ['Dx', 'Dy', 'Dz']) {
    stdout.writeln('const List<List<double>> _kSeg$axis = <List<double>>[');
    stdout.writeln('  <double>[0, 0, 0],');
    for (var f = 1; f <= 5; f++) {
      final b1 = 1 + (f - 1) * 3;
      final s1 = canonJointPos[b1 + 1] - canonJointPos[b1];
      final s2 = canonJointPos[b1 + 2] - canonJointPos[b1 + 1];
      final s3 = fingerTips[f] - canonJointPos[b1 + 2];
      final vals = switch (axis) {
        'Dx' => [s1.x, s2.x, s3.x],
        'Dy' => [s1.y, s2.y, s3.y],
        _ => [s1.z, s2.z, s3.z],
      };
      stdout.writeln(
          '  <double>[${fmtList(vals)}], // ${_kCanonicalNames[b1].split("_")[0]}');
    }
    stdout.writeln('];');
  }
}
