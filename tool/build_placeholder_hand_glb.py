"""Generate a standard glTF 2.0 binary (.glb) rigged 16-bone right-hand model.

Output: assets/models/hand_default.glb
Coordinate convention (Right Hand, 1 unit = 1 piano white-key width):
  +X: right (higher piano keys)
  +Y: forward toward hit line / fallboard
  +Z: up away from keys

Canonical 16-bone hierarchy (matches mw_hand3d.c):
  0: Wrist
  1..3: Thumb1, Thumb2, Thumb3
  4..6: Index1, Index2, Index3
  7..9: Middle1, Middle2, Middle3
  10..12: Ring1, Ring2, Ring3
  13..15: Pinky1, Pinky2, Pinky3

This temporary placeholder .glb exercises the exact same cgltf + LBS skinning +
IK + Z-buffer + MatCap pipeline as any artist-sculpted .glb hand model.
"""

import json
import math
import os
import struct

# 16 canonical bones: (name, parent_index, world_position)
BONES = [
    ("Wrist", -1, (0.00, 0.00, 0.85)),
    # Thumb
    ("Thumb1", 0, (-1.30, 0.95, 0.58)),
    ("Thumb2", 1, (-1.95, 2.15, 0.52)),
    ("Thumb3", 2, (-2.22, 3.15, 0.45)),
    # Index
    ("Index1", 0, (-0.95, 3.25, 0.80)),
    ("Index2", 4, (-0.98, 4.55, 0.78)),
    ("Index3", 5, (-1.00, 5.42, 0.70)),
    # Middle
    ("Middle1", 0, (-0.10, 3.45, 0.86)),
    ("Middle2", 7, (-0.10, 4.88, 0.84)),
    ("Middle3", 8, (-0.10, 5.86, 0.75)),
    # Ring
    ("Ring1", 0, (0.72, 3.28, 0.80)),
    ("Ring2", 10, (0.75, 4.62, 0.78)),
    ("Ring3", 11, (0.77, 5.52, 0.70)),
    # Pinky
    ("Pinky1", 0, (1.46, 2.92, 0.68)),
    ("Pinky2", 13, (1.52, 4.00, 0.66)),
    ("Pinky3", 14, (1.56, 4.76, 0.60)),
]

FINGER_SPECS = [
    # (bone_start_idx, tip_pos, base_rx, base_rz)
    (1, (-2.30, 4.05, 0.38), 0.42, 0.36),  # Thumb
    (4, (-1.00, 6.18, 0.60), 0.34, 0.31),  # Index
    (7, (-0.10, 6.68, 0.64), 0.36, 0.33),  # Middle
    (10, (0.78, 6.24, 0.60), 0.34, 0.31),  # Ring
    (13, (1.58, 5.40, 0.52), 0.29, 0.27),  # Pinky
]


def v_add(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def v_sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def v_mul(a, s):
    return (a[0] * s, a[1] * s, a[2] * s)


def v_dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def v_cross(a, b):
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def v_len(a):
    return math.sqrt(v_dot(a, a))


def v_norm(a):
    l = v_len(a)
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (a[0] / l, a[1] / l, a[2] / l)


def v_lerp(a, b, t):
    return (
        a[0] + (b[0] - a[0]) * t,
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
    )


class MeshData:
    def __init__(self):
        self.positions = []
        self.normals = []
        self.joints = []
        self.weights = []
        self.indices = []

    def add_vertex(self, pos, nrm, j4, w4):
        idx = len(self.positions)
        self.positions.append(pos)
        self.normals.append(v_norm(nrm))
        # Normalize weights
        s = sum(w4)
        if s > 1e-9:
            w4 = tuple(w / s for w in w4)
        else:
            j4 = (0, 0, 0, 0)
            w4 = (1.0, 0.0, 0.0, 0.0)
        self.joints.append(j4)
        self.weights.append(w4)
        return idx

    def add_tri(self, a, b, c):
        self.indices.extend((a, b, c))

    def add_quad(self, a, b, c, d):
        self.add_tri(a, b, c)
        self.add_tri(a, c, d)

    def recompute_smooth_normals(self):
        acc = [[0.0, 0.0, 0.0] for _ in self.positions]
        for i in range(0, len(self.indices), 3):
            ia, ib, ic = self.indices[i], self.indices[i + 1], self.indices[i + 2]
            pa, pb, pc = self.positions[ia], self.positions[ib], self.positions[ic]
            fn = v_cross(v_sub(pb, pa), v_sub(pc, pa))
            for k in (ia, ib, ic):
                acc[k][0] += fn[0]
                acc[k][1] += fn[1]
                acc[k][2] += fn[2]
        for i, n in enumerate(acc):
            self.normals[i] = v_norm(tuple(n))


def add_lofted_palm_and_wrist(mesh: MeshData):
    """Build a sculpted wrist + palm + thenar eminence loft bound to Wrist (with soft thumb1 blend)."""
    # Slice definitions along Y: (y, cx, cz, half_w, half_h, flat_bottom, arch_top)
    slices = [
        (-1.55, 0.15, 0.90, 1.08, 0.56, 0.12, 0.10),
        (-1.00, 0.14, 0.88, 1.12, 0.57, 0.14, 0.10),
        (-0.35, 0.12, 0.86, 1.22, 0.58, 0.18, 0.12),
        (0.30, 0.02, 0.84, 1.48, 0.60, 0.22, 0.15),
        (1.05, -0.04, 0.82, 1.72, 0.62, 0.26, 0.18),
        (1.85, 0.04, 0.80, 1.84, 0.59, 0.30, 0.20),
        (2.55, 0.16, 0.78, 1.76, 0.53, 0.32, 0.18),
        (3.15, 0.20, 0.76, 1.62, 0.45, 0.30, 0.15),
        (3.52, 0.18, 0.75, 1.32, 0.34, 0.25, 0.10),
    ]
    sides = 24
    rings = []
    for y, cx, cz, hw, hh, flat_b, arch_t in slices:
        ring = []
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca = math.cos(ang)
            sa = math.sin(ang)
            # Superellipse cross-section for flat palm + rounded sides + arched back
            sign_c = 1.0 if ca >= 0 else -1.0
            sign_s = 1.0 if sa >= 0 else -1.0
            x_local = sign_c * (abs(ca) ** 0.88) * hw
            z_local = sign_s * (abs(sa) ** 0.82) * hh
            if sa < 0:
                z_local *= 1.0 - flat_b * (-sa)
            else:
                z_local *= 1.0 + arch_t * (sa * sa)

            # Thenar (thumb-base) organic mound on -X side around y in [0.4, 2.2]
            thenar_y = math.exp(-((y - 1.25) / 0.85) ** 2)
            thenar_x = max(0.0, -ca) ** 1.5
            x_local -= 0.28 * thenar_y * thenar_x
            z_local -= 0.12 * thenar_y * thenar_x * (1.0 - max(0.0, sa))

            # Subtle knuckle ridge near y = 3.25 on top (+Z)
            if sa > 0.1:
                knuckle_y = math.exp(-((y - 3.22) / 0.32) ** 2)
                ridge = 0.06 * knuckle_y * sa * (0.5 + 0.5 * math.cos(4.0 * x_local))
                z_local += ridge

            pos = (cx + x_local, y, cz + z_local)
            # Soft weight blend near thumb CMC so thumb root deforms smoothly
            tw = 0.0
            if x_local < -0.9 and 0.4 < y < 2.4:
                tw = min(0.45, max(0.0, (-x_local - 0.9) / 1.4) * thenar_y * 0.55)
            idx = mesh.add_vertex(pos, (ca, 0.0, sa), (0, 1, 0, 0), (1.0 - tw, tw, 0.0, 0.0))
            ring.append(idx)
        rings.append(ring)

    # Connect rings with outward-facing CCW winding
    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for j in range(sides):
            j2 = (j + 1) % sides
            mesh.add_quad(r0[j], r0[j2], r1[j2], r1[j])

    # Cap wrist back (y = -1.55)
    back_center = mesh.add_vertex((0.15, -1.62, 0.90), (0.0, -1.0, 0.0), (0, 0, 0, 0), (1.0, 0.0, 0.0, 0.0))
    for j in range(sides):
        j2 = (j + 1) % sides
        mesh.add_tri(back_center, rings[0][j2], rings[0][j])

    # Cap front knuckle bridge (y = 3.52)
    front_center = mesh.add_vertex((0.18, 3.62, 0.75), (0.0, 1.0, 0.0), (0, 0, 0, 0), (1.0, 0.0, 0.0, 0.0))
    last = rings[-1]
    for j in range(sides):
        j2 = (j + 1) % sides
        mesh.add_tri(front_center, last[j], last[j2])


def add_skinned_finger(mesh: MeshData, bone_start: int, tip_pos, base_rx: float, base_rz: float):
    """Build a smoothly skinned 3-phalanx finger mesh with knuckle contours and rounded fingertip."""
    p0 = BONES[bone_start][2]
    p1 = BONES[bone_start + 1][2]
    p2 = BONES[bone_start + 2][2]
    p3 = tip_pos

    # Start slightly inside the palm so finger base blends seamlessly without gaps
    dir0 = v_norm(v_sub(p1, p0))
    p_root = v_sub(p0, v_mul(dir0, 0.28))

    # Build centerline polyline with parameters u in [0..3] corresponding to segments:
    # u in [-0.2..0]: root blend into wrist; [0..1]: phalanx 1; [1..2]: phalanx 2; [2..3]: phalanx 3 + cap
    samples_u = [
        -0.22, 0.0, 0.22, 0.50, 0.78,
        1.0, 1.25, 1.55, 1.82,
        2.0, 2.28, 2.58, 2.80, 2.93,
    ]
    sides = 14

    def eval_center(u):
        if u < 0.0:
            return v_lerp(p0, p_root, -u / 0.22)
        if u <= 1.0:
            return v_lerp(p0, p1, u)
        if u <= 2.0:
            return v_lerp(p1, p2, u - 1.0)
        return v_lerp(p2, p3, min(1.0, u - 2.0))

    def eval_tangent(u):
        du = 0.02
        return v_norm(v_sub(eval_center(min(3.0, u + du)), eval_center(max(-0.22, u - du))))

    def eval_radii(u):
        t = max(0.0, min(1.0, u / 3.0))
        taper = 1.0 - 0.30 * t
        # Subtle knuckle swell at u=0, 1, 2
        k0 = 0.08 * math.exp(-((u - 0.0) / 0.18) ** 2)
        k1 = 0.07 * math.exp(-((u - 1.0) / 0.16) ** 2)
        k2 = 0.05 * math.exp(-((u - 2.0) / 0.15) ** 2)
        scale = taper * (1.0 + k0 + k1 + k2)
        # Smooth fingertip dome near u > 2.68
        if u > 2.68:
            f = min(1.0, (u - 2.68) / 0.32)
            scale *= math.sqrt(max(0.04, 1.0 - f * f))
        return base_rx * scale, base_rz * scale

    def eval_skin(u):
        # Smooth linear blend weights around each joint for organic bending
        b0, b1, b2 = bone_start, bone_start + 1, bone_start + 2
        if u <= 0.0:
            t = max(0.0, min(1.0, (u + 0.22) / 0.22))
            return (0, b0, 0, 0), (1.0 - t * 0.6, t * 0.6, 0.0, 0.0)
        if u < 0.78:
            if u < 0.18:
                t = u / 0.18
                w_wrist = 0.4 * (1.0 - t)
                return (0, b0, 0, 0), (w_wrist, 1.0 - w_wrist, 0.0, 0.0)
            return (b0, 0, 0, 0), (1.0, 0.0, 0.0, 0.0)
        if u <= 1.22:
            t = (u - 0.78) / 0.44
            return (b0, b1, 0, 0), (1.0 - t, t, 0.0, 0.0)
        if u < 1.80:
            return (b1, 0, 0, 0), (1.0, 0.0, 0.0, 0.0)
        if u <= 2.20:
            t = (u - 1.80) / 0.40
            return (b1, b2, 0, 0), (1.0 - t, t, 0.0, 0.0)
        return (b2, 0, 0, 0), (1.0, 0.0, 0.0, 0.0)

    rings = []
    for u in samples_u:
        c = eval_center(u)
        d = eval_tangent(u)
        side_x = v_norm(v_cross(d, (0.0, 0.0, 1.0)))
        if v_len(side_x) < 1e-4:
            side_x = (1.0, 0.0, 0.0)
        up_z = v_norm(v_cross(side_x, d))
        rx, rz = eval_radii(u)
        j4, w4 = eval_skin(u)
        ring = []
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca = math.cos(ang)
            sa = math.sin(ang)
            # Slightly flatter underside (finger pad)
            z_mod = rz * (0.90 if sa < 0 else 1.0)
            off = v_add(v_mul(side_x, ca * rx), v_mul(up_z, sa * z_mod))
            pos = v_add(c, off)
            nrm = v_norm(v_add(v_mul(side_x, ca / rx), v_mul(up_z, sa / z_mod)))
            ring.append(mesh.add_vertex(pos, nrm, j4, w4))
        rings.append(ring)

    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for j in range(sides):
            j2 = (j + 1) % sides
            mesh.add_quad(r0[j], r0[j2], r1[j2], r1[j])

    # Cap fingertip
    tip_nrm = eval_tangent(3.0)
    tip_idx = mesh.add_vertex(p3, tip_nrm, (bone_start + 2, 0, 0, 0), (1.0, 0.0, 0.0, 0.0))
    last = rings[-1]
    for j in range(sides):
        j2 = (j + 1) % sides
        mesh.add_tri(last[j], last[j2], tip_idx)


def build_glb(output_path: str):
    mesh = MeshData()
    add_lofted_palm_and_wrist(mesh)
    for b_start, tip, rx, rz in FINGER_SPECS:
        add_skinned_finger(mesh, b_start, tip, rx, rz)
    mesh.recompute_smooth_normals()

    n_verts = len(mesh.positions)
    n_idx = len(mesh.indices)
    n_bones = len(BONES)

    # Pack binary buffers (4-byte aligned)
    pos_bytes = bytearray()
    nrm_bytes = bytearray()
    jnt_bytes = bytearray()
    wgt_bytes = bytearray()
    min_p = [1e9, 1e9, 1e9]
    max_p = [-1e9, -1e9, -1e9]

    for i in range(n_verts):
        p = mesh.positions[i]
        for k in range(3):
            min_p[k] = min(min_p[k], p[k])
            max_p[k] = max(max_p[k], p[k])
        pos_bytes.extend(struct.pack("<3f", *p))
        nrm_bytes.extend(struct.pack("<3f", *mesh.normals[i]))
        jnt_bytes.extend(struct.pack("<4B", *mesh.joints[i]))
        wgt_bytes.extend(struct.pack("<4f", *mesh.weights[i]))

    idx_bytes = bytearray()
    for idx in mesh.indices:
        idx_bytes.extend(struct.pack("<H", idx))
    while len(idx_bytes) % 4 != 0:
        idx_bytes.append(0)

    # Inverse bind matrices (column-major 4x4 translation -world_pos)
    ibm_bytes = bytearray()
    for _, _, pos in BONES:
        tx, ty, tz = -pos[0], -pos[1], -pos[2]
        mat = [
            1.0, 0.0, 0.0, 0.0,
            0.0, 1.0, 0.0, 0.0,
            0.0, 0.0, 1.0, 0.0,
            tx,  ty,  tz,  1.0,
        ]
        ibm_bytes.extend(struct.pack("<16f", *mat))

    # Concatenate binary chunk
    chunks = [pos_bytes, nrm_bytes, jnt_bytes, wgt_bytes, idx_bytes, ibm_bytes]
    offsets = []
    bin_blob = bytearray()
    for c in chunks:
        offsets.append((len(bin_blob), len(c)))
        bin_blob.extend(c)
        while len(bin_blob) % 4 != 0:
            bin_blob.append(0)

    # Build glTF nodes: 0..15 = bones, 16 = skinned hand mesh node
    nodes = []
    children_map = {i: [] for i in range(n_bones)}
    for i, (name, parent, pos) in enumerate(BONES):
        if parent >= 0:
            children_map[parent].append(i)

    for i, (name, parent, pos) in enumerate(BONES):
        if parent >= 0:
            ppos = BONES[parent][2]
            t = [pos[0] - ppos[0], pos[1] - ppos[1], pos[2] - ppos[2]]
        else:
            t = [pos[0], pos[1], pos[2]]
        node = {"name": name, "translation": [round(x, 5) for x in t]}
        if children_map[i]:
            node["children"] = children_map[i]
        nodes.append(node)

    mesh_node_idx = len(nodes)
    nodes.append({"name": "HandMesh", "mesh": 0, "skin": 0})

    gltf = {
        "asset": {"version": "2.0", "generator": "SEEPIANO build_placeholder_hand_glb.py"},
        "scene": 0,
        "scenes": [{"nodes": [0, mesh_node_idx]}],
        "nodes": nodes,
        "skins": [
            {
                "name": "HandSkin",
                "joints": list(range(n_bones)),
                "skeleton": 0,
                "inverseBindMatrices": 5,
            }
        ],
        "meshes": [
            {
                "name": "RightHand",
                "primitives": [
                    {
                        "attributes": {
                            "POSITION": 0,
                            "NORMAL": 1,
                            "JOINTS_0": 2,
                            "WEIGHTS_0": 3,
                        },
                        "indices": 4,
                        "mode": 4,
                    }
                ],
            }
        ],
        "buffers": [{"byteLength": len(bin_blob)}],
        "bufferViews": [
            {"buffer": 0, "byteOffset": offsets[0][0], "byteLength": offsets[0][1], "target": 34962},
            {"buffer": 0, "byteOffset": offsets[1][0], "byteLength": offsets[1][1], "target": 34962},
            {"buffer": 0, "byteOffset": offsets[2][0], "byteLength": offsets[2][1], "target": 34962},
            {"buffer": 0, "byteOffset": offsets[3][0], "byteLength": offsets[3][1], "target": 34962},
            {"buffer": 0, "byteOffset": offsets[4][0], "byteLength": n_idx * 2, "target": 34963},
            {"buffer": 0, "byteOffset": offsets[5][0], "byteLength": offsets[5][1]},
        ],
        "accessors": [
            {
                "bufferView": 0,
                "componentType": 5126,
                "count": n_verts,
                "type": "VEC3",
                "min": [round(x, 5) for x in min_p],
                "max": [round(x, 5) for x in max_p],
            },
            {"bufferView": 1, "componentType": 5126, "count": n_verts, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5121, "count": n_verts, "type": "VEC4"},
            {"bufferView": 3, "componentType": 5126, "count": n_verts, "type": "VEC4"},
            {"bufferView": 4, "componentType": 5123, "count": n_idx, "type": "SCALAR"},
            {"bufferView": 5, "componentType": 5126, "count": n_bones, "type": "MAT4"},
        ],
    }

    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(json_bytes) % 4 != 0:
        json_bytes += b" "

    total_len = 12 + 8 + len(json_bytes) + 8 + len(bin_blob)
    os.makedirs(os.path.dirname(output_path), exist_ok=True)
    with open(output_path, "wb") as f:
        # GLB header: magic, version=2, total_len
        f.write(struct.pack("<III", 0x46546C67, 2, total_len))
        # JSON chunk
        f.write(struct.pack("<II", len(json_bytes), 0x4E4F534A))
        f.write(json_bytes)
        # BIN chunk
        f.write(struct.pack("<II", len(bin_blob), 0x004E4942))
        f.write(bin_blob)

    print(
        f"Wrote {output_path}: {total_len} bytes, {n_verts} verts, "
        f"{n_idx // 3} tris, {n_bones} bones"
    )


if __name__ == "__main__":
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    build_glb(os.path.join(root, "assets", "models", "hand_default.glb"))
