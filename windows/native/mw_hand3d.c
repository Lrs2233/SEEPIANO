/*
 * mw_hand3d.c — SEEPIANO 原生 3D 虚拟双手渲染引擎（C11，Windows DLL + Android .so 共用）。
 *
 * 管线（零 Flutter 原生插件）：
 *   1. cgltf (MIT) 解析标准 glTF 2.0 二进制 (.glb) 骨骼手模；
 *   2. 自动映射 16 根标准钢琴手骨骼（支持通用/Mixamo/Blender/OpenXR 命名）+ X 镜像左手；
 *   3. 线性混合蒙皮 (LBS) + 顶部弱透视投影（Z=0 琴键面零视差对齐）；
 *   4. 精确 Z-Buffer 软光栅 + 双风格着色（0 = 哑光写实皮肤 MatCap，1 = 全息线框 Holographic Wireframe）；
 *   5. 懒加载 & 卸载即彻底释放全部内存（关闭 3D 双手时零 CPU / 零内存开销）。
 */
#include <ctype.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#define MW_EXPORT __declspec(dllexport)
#else
#define MW_EXPORT __attribute__((visibility("default")))
#endif

#define CGLTF_IMPLEMENTATION
#include "cgltf.h"

#define MW_HAND_MAX_BONES 64
#define MW_HAND_CANONICAL_BONES 16
#define MW_MATCAP_SIZE 256
#define MW_MAX_FB_W 1280
#define MW_MAX_FB_H 512

typedef struct {
    int loaded;

    int vert_count;
    int tri_count;
    float *pos;       /* 3 * vert_count */
    float *nrm;       /* 3 * vert_count */
    float *uv;        /* 2 * vert_count（解剖流向 UV，供全息线框贴合五指走向） */
    uint8_t *jidx;    /* 4 * vert_count */
    float *jwgt;      /* 4 * vert_count */
    uint32_t *indices;/* 3 * tri_count */

    int bone_count;
    int parent[MW_HAND_MAX_BONES];
    float rest_local[MW_HAND_MAX_BONES][16];
    float ibm[MW_HAND_MAX_BONES][16];
    int canonical_to_bone[MW_HAND_CANONICAL_BONES];

    /* 帧复用暂存缓冲（无每帧 malloc） */
    float *sk_pos;    /* 3 * vert_count */
    float *sk_nrm;    /* 3 * vert_count */
    float *proj_x;    /* vert_count */
    float *proj_y;    /* vert_count */
    float *proj_z;    /* vert_count */

    int fb_w;
    int fb_h;
    uint8_t *fb_rgba; /* fb_w * fb_h * 4 */
    float *fb_z;      /* fb_w * fb_h */

    int matcap_ready;
    uint8_t matcap[3][MW_MATCAP_SIZE * MW_MATCAP_SIZE * 4];
} MwHand3dState;

static MwHand3dState g_h = {0};

/* ---------------- 数学工具（列主序 4x4，与 glTF 一致） ---------------- */

static inline float mw_clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static void mat4_identity(float *m) {
    memset(m, 0, sizeof(float) * 16);
    m[0] = m[5] = m[10] = m[15] = 1.0f;
}

static void mat4_mul(float *out, const float *a, const float *b) {
    float r[16];
    for (int c = 0; c < 4; c++) {
        for (int row = 0; row < 4; row++) {
            r[c * 4 + row] =
                a[0 * 4 + row] * b[c * 4 + 0] +
                a[1 * 4 + row] * b[c * 4 + 1] +
                a[2 * 4 + row] * b[c * 4 + 2] +
                a[3 * 4 + row] * b[c * 4 + 3];
        }
    }
    memcpy(out, r, sizeof(r));
}

/* 欧拉旋转 Rz(splay) * Ry(twist) * Rx(-flex)：flex > 0 时 +Y 指骨向下(-Z)弯曲按琴键 */
static void mat4_from_euler_flex_splay_twist(
    float *m, float flex_rx, float splay_rz, float twist_ry) {
    float ax = -flex_rx;
    float ay = twist_ry;
    float az = splay_rz;

    float cx = cosf(ax), sx = sinf(ax);
    float cy = cosf(ay), sy = sinf(ay);
    float cz = cosf(az), sz = sinf(az);

    /* R = Rz * Ry * Rx */
    mat4_identity(m);
    m[0]  = cz * cy;
    m[1]  = sz * cy;
    m[2]  = -sy;

    m[4]  = cz * sy * sx - sz * cx;
    m[5]  = sz * sy * sx + cz * cx;
    m[6]  = cy * sx;

    m[8]  = cz * sy * cx + sz * sx;
    m[9]  = sz * sy * cx - cz * sx;
    m[10] = cy * cx;
}

static void mat4_from_trs(
    float *m,
    const float t[3],
    const float q[4], /* xyzw */
    const float s[3]) {
    float x = q[0], y = q[1], z = q[2], w = q[3];
    float xx = x * x, yy = y * y, zz = z * z;
    float xy = x * y, xz = x * z, yz = y * z;
    float wx = w * x, wy = w * y, wz = w * z;

    m[0]  = (1.0f - 2.0f * (yy + zz)) * s[0];
    m[1]  = (2.0f * (xy + wz)) * s[0];
    m[2]  = (2.0f * (xz - wy)) * s[0];
    m[3]  = 0.0f;

    m[4]  = (2.0f * (xy - wz)) * s[1];
    m[5]  = (1.0f - 2.0f * (xx + zz)) * s[1];
    m[6]  = (2.0f * (yz + wx)) * s[1];
    m[7]  = 0.0f;

    m[8]  = (2.0f * (xz + wy)) * s[2];
    m[9]  = (2.0f * (yz - wx)) * s[2];
    m[10] = (1.0f - 2.0f * (xx + yy)) * s[2];
    m[11] = 0.0f;

    m[12] = t[0];
    m[13] = t[1];
    m[14] = t[2];
    m[15] = 1.0f;
}

/* ---------------- 预计算 256x256 MatCap 材质球（3 种风格） ---------------- */

static void build_matcaps(void) {
    if (g_h.matcap_ready) return;

    /* 略带侧逆角的三点光方向（拉出手背肌腱、骨节与指甲的柔和立体阴影，避免顶光过曝） */
    float klen = sqrtf(0.56f * 0.56f + 0.46f * 0.46f + 0.69f * 0.69f);
    float kx = -0.56f / klen, ky = 0.46f / klen, kz = 0.69f / klen;

    float flen = sqrtf(0.65f * 0.65f + 0.25f * 0.25f + 0.72f * 0.72f);
    float fx = 0.65f / flen, fy = -0.25f / flen, fz = 0.72f / flen;

    /* Blinn-Phong 半程向量 */
    float hx = kx, hy = ky, hz = kz + 1.0f;
    float hlen = sqrtf(hx * hx + hy * hy + hz * hz);
    hx /= hlen; hy /= hlen; hz /= hlen;

    for (int py = 0; py < MW_MATCAP_SIZE; py++) {
        float ny = 1.0f - 2.0f * ((float)py + 0.5f) / (float)MW_MATCAP_SIZE;
        for (int px = 0; px < MW_MATCAP_SIZE; px++) {
            float nx = 2.0f * ((float)px + 0.5f) / (float)MW_MATCAP_SIZE - 1.0f;
            float r2 = nx * nx + ny * ny;
            float nz = r2 < 1.0f ? sqrtf(1.0f - r2) : 0.0f;
            if (r2 > 1.0f) {
                float inv = 1.0f / sqrtf(r2);
                nx *= inv;
                ny *= inv;
                nz = 0.0f;
            }

            float ndl = nx * kx + ny * ky + nz * kz;
            float diff = mw_clampf(ndl, 0.0f, 1.0f);
            float fill = mw_clampf(nx * fx + ny * fy + nz * fz, 0.0f, 1.0f);
            float ndh = mw_clampf(nx * hx + ny * hy + nz * hz, 0.0f, 1.0f);
            float fresnel = powf(1.0f - mw_clampf(nz, 0.0f, 1.0f), 2.8f);
            float hemi = 0.5f + 0.5f * ny;

            int idx = (py * MW_MATCAP_SIZE + px) * 4;

            /* 风格 0：写实皮肤（哑光丝绒肤质，克制柔和高光绝不塑料反光，侧光凸显手背肌腱与骨节明暗） */
            {
                float wrap = mw_clampf((ndl + 0.22f) / 1.22f, 0.0f, 1.0f);
                /* 平滑 S 曲线微增强中调反差，让手背肌腱与指节转折更有层次 */
                float tone = wrap * wrap * (3.0f - 2.0f * wrap);
                float sss = expf(-powf((ndl - 0.02f) / 0.34f, 2.0f)) * 0.14f;
                float spec = powf(ndh, 18.0f) * 0.055f;
                float r = 0.22f + 0.56f * tone + 0.08f * fill + sss * 0.55f + spec + fresnel * 0.05f;
                float g = 0.14f + 0.44f * tone + 0.06f * fill + sss * 0.16f + spec * 0.90f + fresnel * 0.04f;
                float b = 0.11f + 0.35f * tone + 0.05f * fill + sss * 0.06f + spec * 0.82f + fresnel * 0.04f;
                g_h.matcap[0][idx + 0] = (uint8_t)(mw_clampf(r, 0.0f, 0.92f) * 255.0f);
                g_h.matcap[0][idx + 1] = (uint8_t)(mw_clampf(g, 0.0f, 0.82f) * 255.0f);
                g_h.matcap[0][idx + 2] = (uint8_t)(mw_clampf(b, 0.0f, 0.74f) * 255.0f);
                g_h.matcap[0][idx + 3] = 255;
            }

            /* 风格 1：磨砂玻璃 / 水晶（细腻雾面通透感 + 克制锐利边缘高光，不再刺眼泛白） */
            {
                float spec1 = powf(ndh, 52.0f) * 0.42f;
                float spec2 = powf(mw_clampf(nx * 0.4f - ny * 0.5f + nz * 0.76f, 0.0f, 1.0f), 20.0f) * 0.14f;
                float rim = powf(1.0f - mw_clampf(nz, 0.0f, 1.0f), 2.1f);
                float lum = 0.34f + 0.32f * diff + 0.10f * hemi + rim * 0.34f + spec1 + spec2;
                float alpha = mw_clampf(0.30f + 0.56f * rim + 0.30f * spec1, 0.0f, 0.94f);
                g_h.matcap[1][idx + 0] = (uint8_t)(mw_clampf(lum * 0.95f, 0.0f, 0.95f) * 255.0f);
                g_h.matcap[1][idx + 1] = (uint8_t)(mw_clampf(lum * 0.98f, 0.0f, 0.96f) * 255.0f);
                g_h.matcap[1][idx + 2] = (uint8_t)(mw_clampf(lum * 1.04f, 0.0f, 0.98f) * 255.0f);
                g_h.matcap[1][idx + 3] = (uint8_t)(alpha * 255.0f);
            }

            /* 风格 2：极简黏土（M3 哑光石膏/陶土雕刻质感，无油光过曝，立体影调丰富） */
            {
                float soft_diff = mw_clampf((ndl + 0.18f) / 1.18f, 0.0f, 1.0f);
                float spec = powf(ndh, 14.0f) * 0.045f;
                float lum = 0.24f + 0.52f * soft_diff + 0.10f * hemi + 0.07f * fill + spec + fresnel * 0.06f;
                uint8_t v = (uint8_t)(mw_clampf(lum, 0.0f, 0.90f) * 255.0f);
                g_h.matcap[2][idx + 0] = v;
                g_h.matcap[2][idx + 1] = v;
                g_h.matcap[2][idx + 2] = v;
                g_h.matcap[2][idx + 3] = 255;
            }
        }
    }
    g_h.matcap_ready = 1;
}

/* ---------------- 骨骼名称自动映射（兼容通用/Mixamo/Blender/OpenXR） ---------------- */

static int str_contains_ci(const char *hay, const char *needle) {
    if (!hay || !needle || !*needle) return 0;
    size_t nlen = strlen(needle);
    for (const char *p = hay; *p; p++) {
        size_t i = 0;
        while (i < nlen && p[i] &&
               tolower((unsigned char)p[i]) == tolower((unsigned char)needle[i])) {
            i++;
        }
        if (i == nlen) return 1;
    }
    return 0;
}

static int detect_phalanx(const char *name) {
    if (str_contains_ci(name, "dist") || str_contains_ci(name, "3") ||
        str_contains_ci(name, "03") || str_contains_ci(name, "_ip")) {
        return 2;
    }
    if (str_contains_ci(name, "inter") || str_contains_ci(name, "pip") ||
        str_contains_ci(name, "2") || str_contains_ci(name, "02")) {
        return 1;
    }
    if (str_contains_ci(name, "prox") || str_contains_ci(name, "mcp") ||
        str_contains_ci(name, "cmc") || str_contains_ci(name, "meta") ||
        str_contains_ci(name, "1") || str_contains_ci(name, "01")) {
        return 0;
    }
    return -1;
}

static int map_canonical_slot(const char *name) {
    if (!name || !*name) return -1;
    int ph = detect_phalanx(name);
    if (str_contains_ci(name, "thumb")) {
        return ph >= 0 ? (1 + ph) : -1;
    }
    if (str_contains_ci(name, "index")) {
        return ph >= 0 ? (4 + ph) : -1;
    }
    if (str_contains_ci(name, "middle") || str_contains_ci(name, "f_middle")) {
        return ph >= 0 ? (7 + ph) : -1;
    }
    if (str_contains_ci(name, "ring")) {
        return ph >= 0 ? (10 + ph) : -1;
    }
    if (str_contains_ci(name, "pinky") || str_contains_ci(name, "little")) {
        return ph >= 0 ? (13 + ph) : -1;
    }
    if (str_contains_ci(name, "wrist") || str_contains_ci(name, "hand")) {
        return 0;
    }
    return -1;
}

/* ---------------- 加载 & 卸载 .glb ---------------- */

static void free_mesh_buffers(void) {
    free(g_h.pos);     g_h.pos = NULL;
    free(g_h.nrm);     g_h.nrm = NULL;
    free(g_h.uv);      g_h.uv = NULL;
    free(g_h.jidx);    g_h.jidx = NULL;
    free(g_h.jwgt);    g_h.jwgt = NULL;
    free(g_h.indices); g_h.indices = NULL;
    free(g_h.sk_pos);  g_h.sk_pos = NULL;
    free(g_h.sk_nrm);  g_h.sk_nrm = NULL;
    free(g_h.proj_x);  g_h.proj_x = NULL;
    free(g_h.proj_y);  g_h.proj_y = NULL;
    free(g_h.proj_z);  g_h.proj_z = NULL;
    g_h.vert_count = 0;
    g_h.tri_count = 0;
    g_h.bone_count = 0;
    g_h.loaded = 0;
}

MW_EXPORT void mw_hand3d_unload(void) {
    free_mesh_buffers();
    free(g_h.fb_rgba); g_h.fb_rgba = NULL;
    free(g_h.fb_z);    g_h.fb_z = NULL;
    g_h.fb_w = 0;
    g_h.fb_h = 0;
}

MW_EXPORT int mw_hand3d_is_loaded(void) {
    return g_h.loaded;
}

MW_EXPORT int mw_hand3d_mesh_info(int *out_verts, int *out_tris, int *out_bones) {
    if (!g_h.loaded) return 0;
    if (out_verts) *out_verts = g_h.vert_count;
    if (out_tris) *out_tris = g_h.tri_count;
    if (out_bones) *out_bones = g_h.bone_count;
    return 1;
}

static int find_node_in_joints(const cgltf_skin *skin, const cgltf_node *node) {
    if (!skin || !node) return -1;
    for (cgltf_size i = 0; i < skin->joints_count && i < MW_HAND_MAX_BONES; i++) {
        if (skin->joints[i] == node) return (int)i;
    }
    return -1;
}

MW_EXPORT int mw_hand3d_load_glb(const uint8_t *data, int byte_length) {
    if (!data || byte_length < 20) return 0;

    free_mesh_buffers();
    build_matcaps();

    cgltf_options opts;
    memset(&opts, 0, sizeof(opts));
    cgltf_data *gltf = NULL;
    if (cgltf_parse(&opts, data, (cgltf_size)byte_length, &gltf) != cgltf_result_success) {
        return 0;
    }
    if (cgltf_load_buffers(&opts, gltf, NULL) != cgltf_result_success) {
        cgltf_free(gltf);
        return 0;
    }

    /* 找第一个带三角形的 mesh 与可选 skin */
    const cgltf_mesh *target_mesh = NULL;
    const cgltf_skin *target_skin = NULL;
    for (cgltf_size i = 0; i < gltf->nodes_count; i++) {
        if (gltf->nodes[i].mesh) {
            target_mesh = gltf->nodes[i].mesh;
            target_skin = gltf->nodes[i].skin;
            break;
        }
    }
    if (!target_mesh && gltf->meshes_count > 0) {
        target_mesh = &gltf->meshes[0];
        if (gltf->skins_count > 0) target_skin = &gltf->skins[0];
    }
    if (!target_mesh) {
        cgltf_free(gltf);
        return 0;
    }

    /* 统计总顶点与总三角形数 */
    size_t total_verts = 0;
    size_t total_indices = 0;
    for (cgltf_size p = 0; p < target_mesh->primitives_count; p++) {
        const cgltf_primitive *prim = &target_mesh->primitives[p];
        if (prim->type != cgltf_primitive_type_triangles) continue;
        const cgltf_accessor *pos_acc = NULL;
        for (cgltf_size a = 0; a < prim->attributes_count; a++) {
            if (prim->attributes[a].type == cgltf_attribute_type_position) {
                pos_acc = prim->attributes[a].data;
                break;
            }
        }
        if (!pos_acc) continue;
        total_verts += pos_acc->count;
        total_indices += prim->indices ? prim->indices->count : pos_acc->count;
    }
    if (total_verts == 0 || total_indices < 3) {
        cgltf_free(gltf);
        return 0;
    }

    g_h.vert_count = (int)total_verts;
    g_h.tri_count = (int)(total_indices / 3);
    g_h.pos = (float *)calloc(total_verts * 3, sizeof(float));
    g_h.nrm = (float *)calloc(total_verts * 3, sizeof(float));
    g_h.uv = (float *)calloc(total_verts * 2, sizeof(float));
    g_h.jidx = (uint8_t *)calloc(total_verts * 4, sizeof(uint8_t));
    g_h.jwgt = (float *)calloc(total_verts * 4, sizeof(float));
    g_h.indices = (uint32_t *)calloc(total_indices, sizeof(uint32_t));
    g_h.sk_pos = (float *)malloc(total_verts * 3 * sizeof(float));
    g_h.sk_nrm = (float *)malloc(total_verts * 3 * sizeof(float));
    g_h.proj_x = (float *)malloc(total_verts * sizeof(float));
    g_h.proj_y = (float *)malloc(total_verts * sizeof(float));
    g_h.proj_z = (float *)malloc(total_verts * sizeof(float));

    if (!g_h.pos || !g_h.nrm || !g_h.uv || !g_h.jidx || !g_h.jwgt || !g_h.indices ||
        !g_h.sk_pos || !g_h.sk_nrm || !g_h.proj_x || !g_h.proj_y || !g_h.proj_z) {
        cgltf_free(gltf);
        free_mesh_buffers();
        return 0;
    }

    /* 读取全部 primitive 属性 */
    size_t v_base = 0;
    size_t i_base = 0;
    for (cgltf_size p = 0; p < target_mesh->primitives_count; p++) {
        const cgltf_primitive *prim = &target_mesh->primitives[p];
        if (prim->type != cgltf_primitive_type_triangles) continue;
        const cgltf_accessor *pos_acc = NULL;
        const cgltf_accessor *nrm_acc = NULL;
        const cgltf_accessor *uv_acc = NULL;
        const cgltf_accessor *jnt_acc = NULL;
        const cgltf_accessor *wgt_acc = NULL;
        for (cgltf_size a = 0; a < prim->attributes_count; a++) {
            switch (prim->attributes[a].type) {
                case cgltf_attribute_type_position: pos_acc = prim->attributes[a].data; break;
                case cgltf_attribute_type_normal:   nrm_acc = prim->attributes[a].data; break;
                case cgltf_attribute_type_texcoord: if (!uv_acc) uv_acc = prim->attributes[a].data; break;
                case cgltf_attribute_type_joints:   if (!jnt_acc) jnt_acc = prim->attributes[a].data; break;
                case cgltf_attribute_type_weights:  if (!wgt_acc) wgt_acc = prim->attributes[a].data; break;
                default: break;
            }
        }
        if (!pos_acc) continue;

        for (cgltf_size v = 0; v < pos_acc->count; v++) {
            size_t dst = v_base + v;
            cgltf_accessor_read_float(pos_acc, v, &g_h.pos[dst * 3], 3);
            if (nrm_acc && v < nrm_acc->count) {
                cgltf_accessor_read_float(nrm_acc, v, &g_h.nrm[dst * 3], 3);
            } else {
                g_h.nrm[dst * 3 + 2] = 1.0f;
            }
            if (uv_acc && v < uv_acc->count) {
                cgltf_accessor_read_float(uv_acc, v, &g_h.uv[dst * 2], 2);
            } else {
                g_h.uv[dst * 2 + 0] = g_h.pos[dst * 3 + 0] * 2.8f;
                g_h.uv[dst * 2 + 1] = g_h.pos[dst * 3 + 1] * 2.4f;
            }
            if (jnt_acc && wgt_acc && v < jnt_acc->count && v < wgt_acc->count) {
                cgltf_uint jtmp[4] = {0, 0, 0, 0};
                float wtmp[4] = {1.0f, 0.0f, 0.0f, 0.0f};
                cgltf_accessor_read_uint(jnt_acc, v, jtmp, 4);
                cgltf_accessor_read_float(wgt_acc, v, wtmp, 4);
                float sum = wtmp[0] + wtmp[1] + wtmp[2] + wtmp[3];
                if (sum > 1e-6f) {
                    for (int k = 0; k < 4; k++) {
                        g_h.jidx[dst * 4 + k] = (uint8_t)(jtmp[k] < MW_HAND_MAX_BONES ? jtmp[k] : 0);
                        g_h.jwgt[dst * 4 + k] = wtmp[k] / sum;
                    }
                } else {
                    g_h.jwgt[dst * 4 + 0] = 1.0f;
                }
            } else {
                g_h.jwgt[dst * 4 + 0] = 1.0f;
            }
        }

        if (prim->indices) {
            for (cgltf_size k = 0; k < prim->indices->count; k++) {
                g_h.indices[i_base + k] = (uint32_t)(v_base + cgltf_accessor_read_index(prim->indices, k));
            }
            i_base += prim->indices->count;
        } else {
            for (cgltf_size k = 0; k < pos_acc->count; k++) {
                g_h.indices[i_base + k] = (uint32_t)(v_base + k);
            }
            i_base += pos_acc->count;
        }
        v_base += pos_acc->count;
    }

    /* 解析骨骼与逆绑定矩阵 */
    for (int i = 0; i < MW_HAND_CANONICAL_BONES; i++) {
        g_h.canonical_to_bone[i] = -1;
    }
    if (target_skin && target_skin->joints_count > 0) {
        int nb = (int)target_skin->joints_count;
        if (nb > MW_HAND_MAX_BONES) nb = MW_HAND_MAX_BONES;
        g_h.bone_count = nb;
        for (int b = 0; b < nb; b++) {
            const cgltf_node *jn = target_skin->joints[b];
            g_h.parent[b] = find_node_in_joints(target_skin, jn->parent);
            if (jn->has_matrix) {
                memcpy(g_h.rest_local[b], jn->matrix, sizeof(float) * 16);
            } else {
                float t[3] = {0, 0, 0};
                float q[4] = {0, 0, 0, 1};
                float s[3] = {1, 1, 1};
                if (jn->has_translation) memcpy(t, jn->translation, sizeof(t));
                if (jn->has_rotation)    memcpy(q, jn->rotation, sizeof(q));
                if (jn->has_scale)       memcpy(s, jn->scale, sizeof(s));
                mat4_from_trs(g_h.rest_local[b], t, q, s);
            }
            if (target_skin->inverse_bind_matrices &&
                (cgltf_size)b < target_skin->inverse_bind_matrices->count) {
                cgltf_accessor_read_float(
                    target_skin->inverse_bind_matrices, (cgltf_size)b, g_h.ibm[b], 16);
            } else {
                mat4_identity(g_h.ibm[b]);
            }
            int slot = map_canonical_slot(jn->name);
            if (slot >= 0 && slot < MW_HAND_CANONICAL_BONES && g_h.canonical_to_bone[slot] < 0) {
                g_h.canonical_to_bone[slot] = b;
            }
        }
        /* 若有 16 根骨骼且部分未按名匹配，按顺序兜底绑定 */
        if (nb == MW_HAND_CANONICAL_BONES) {
            for (int s = 0; s < MW_HAND_CANONICAL_BONES; s++) {
                if (g_h.canonical_to_bone[s] < 0) g_h.canonical_to_bone[s] = s;
            }
        }
    } else {
        g_h.bone_count = 1;
        g_h.parent[0] = -1;
        mat4_identity(g_h.rest_local[0]);
        mat4_identity(g_h.ibm[0]);
        g_h.canonical_to_bone[0] = 0;
    }

    cgltf_free(gltf);
    g_h.loaded = 1;
    return 1;
}

/* ---------------- 软光栅 + Z-Buffer + MatCap 着色 ---------------- */

static int ensure_fb(int w, int h) {
    if (w < 1 || h < 1 || w > MW_MAX_FB_W || h > MW_MAX_FB_H) return 0;
    if (g_h.fb_w == w && g_h.fb_h == h && g_h.fb_rgba && g_h.fb_z) return 1;
    free(g_h.fb_rgba);
    free(g_h.fb_z);
    g_h.fb_rgba = (uint8_t *)malloc((size_t)w * (size_t)h * 4);
    g_h.fb_z = (float *)malloc((size_t)w * (size_t)h * sizeof(float));
    if (!g_h.fb_rgba || !g_h.fb_z) {
        free(g_h.fb_rgba); g_h.fb_rgba = NULL;
        free(g_h.fb_z);    g_h.fb_z = NULL;
        g_h.fb_w = 0;
        g_h.fb_h = 0;
        return 0;
    }
    g_h.fb_w = w;
    g_h.fb_h = h;
    return 1;
}

static inline float edge_fn(float ax, float ay, float bx, float by, float cx, float cy) {
    return (cx - ax) * (by - ay) - (cy - ay) * (bx - ax);
}

/* 渲染单只手到当前帧缓冲 */
static void render_one_hand(
    const float *pose, /* 56 floats */
    const float *cam,  /* 8 floats */
    int style,
    float opacity,
    uint32_t tint_argb,
    int diag_mode,       /* 0 = 直线斜线, 1 = 沿手指弧线, 2 = 关闭（极简） */
    float diag_strength, /* 斜向流线亮度权重 0..1 */
    float diag_width,    /* 斜向流线粗细（UV 单位，0.082 = 默认） */
    float diag_density) { /* 斜向流线密度倍率 */
    if (!pose || !g_h.loaded) return;

    float wrist_x = pose[0];
    float wrist_y = pose[1];
    float wrist_z = pose[2];
    float wrist_pitch = pose[3];
    float wrist_yaw = pose[4];
    float wrist_roll = pose[5];
    float hand_scale_x = pose[6] > 0.01f ? pose[6] : 1.0f;
    float hand_scale_y = cam[5] > 0.01f ? cam[5] : hand_scale_x;
    float hand_scale_z = hand_scale_x;
    int mirror_x = pose[7] > 0.5f ? 1 : 0;

    /* 每个骨骼的局部附加旋转（由 16 槽位填入） */
    float bone_pose_rot[MW_HAND_MAX_BONES][16];
    int bone_has_rot[MW_HAND_MAX_BONES];
    memset(bone_has_rot, 0, sizeof(bone_has_rot));

    for (int s = 0; s < MW_HAND_CANONICAL_BONES; s++) {
        int b = g_h.canonical_to_bone[s];
        if (b < 0 || b >= g_h.bone_count) continue;
        float flex = pose[8 + s * 3 + 0];
        float splay = pose[8 + s * 3 + 1];
        float twist = pose[8 + s * 3 + 2];
        if (fabsf(flex) > 1e-5f || fabsf(splay) > 1e-5f || fabsf(twist) > 1e-5f) {
            mat4_from_euler_flex_splay_twist(bone_pose_rot[b], flex, splay, twist);
            bone_has_rot[b] = 1;
        }
    }

    /* 1) 前向运动学：计算每个骨骼的 global 与 skin 矩阵 */
    float global_m[MW_HAND_MAX_BONES][16];
    float skin_m[MW_HAND_MAX_BONES][16];
    int computed[MW_HAND_MAX_BONES];
    memset(computed, 0, sizeof(computed));

    /* 多遍拓扑更新（防止 glTF joints 未严格按父在前排序） */
    for (int pass = 0; pass < g_h.bone_count; pass++) {
        int any = 0;
        for (int b = 0; b < g_h.bone_count; b++) {
            if (computed[b]) continue;
            int par = g_h.parent[b];
            if (par >= 0 && !computed[par]) continue;

            float local[16];
            if (bone_has_rot[b]) {
                mat4_mul(local, g_h.rest_local[b], bone_pose_rot[b]);
            } else {
                memcpy(local, g_h.rest_local[b], sizeof(local));
            }
            if (par >= 0) {
                mat4_mul(global_m[b], global_m[par], local);
            } else {
                memcpy(global_m[b], local, sizeof(local));
            }
            computed[b] = 1;
            any = 1;
        }
        if (!any) break;
    }

    /* 构造手整体在世界（白键坐标系）的变换矩阵：平移 + 整体姿态旋转 + 缩放 + 可选 X 镜像 */
    float root_rot[16];
    mat4_from_euler_flex_splay_twist(root_rot, wrist_pitch, wrist_yaw, wrist_roll);

    float root_m[16];
    mat4_identity(root_m);
    float sx_m = mirror_x ? -hand_scale_x : hand_scale_x;
    /* root_m = T(wrist) * root_rot * S(sx_m, hand_scale_y, hand_scale_z) */
    for (int r = 0; r < 3; r++) {
        root_m[0 * 4 + r] = root_rot[0 * 4 + r] * sx_m;
        root_m[1 * 4 + r] = root_rot[1 * 4 + r] * hand_scale_y;
        root_m[2 * 4 + r] = root_rot[2 * 4 + r] * hand_scale_z;
    }
    root_m[12] = wrist_x;
    root_m[13] = wrist_y;
    root_m[14] = wrist_z;

    for (int b = 0; b < g_h.bone_count; b++) {
        float m_tmp[16];
        mat4_mul(m_tmp, global_m[b], g_h.ibm[b]);
        mat4_mul(skin_m[b], root_m, m_tmp);
    }

    /* 2) 线性混合蒙皮 + 投影到屏幕像素 */
    float scroll_wk = cam[0];
    float vis_wk = cam[1] > 0.1f ? cam[1] : 52.0f;
    float overlay_top_wk = cam[2] > 0.1f ? cam[2] : 6.0f;
    float overlay_h_wk = cam[3] > 0.1f ? cam[3] : 6.0f;
    float z_cam = cam[4] > 4.0f ? cam[4] : 28.0f;

    /* 横向透视以当前手腕为中心，避免 88 键左右两端因广角视差偏离琴键 */
    float cam_cx = wrist_x;
    float cam_cy = wrist_y - 2.0f;
    float inv_vis_w = (float)g_h.fb_w / vis_wk;
    float inv_ov_h = (float)g_h.fb_h / overlay_h_wk;

    for (int v = 0; v < g_h.vert_count; v++) {
        float px = g_h.pos[v * 3 + 0];
        float py = g_h.pos[v * 3 + 1];
        float pz = g_h.pos[v * 3 + 2];
        float nx = g_h.nrm[v * 3 + 0];
        float ny = g_h.nrm[v * 3 + 1];
        float nz = g_h.nrm[v * 3 + 2];

        float wx = 0.0f, wy = 0.0f, wz = 0.0f;
        float wnx = 0.0f, wny = 0.0f, wnz = 0.0f;

        for (int k = 0; k < 4; k++) {
            float w = g_h.jwgt[v * 4 + k];
            if (w <= 1e-5f) continue;
            int b = g_h.jidx[v * 4 + k];
            if (b >= g_h.bone_count) b = 0;
            const float *m = skin_m[b];
            wx  += w * (m[0] * px + m[4] * py + m[8]  * pz + m[12]);
            wy  += w * (m[1] * px + m[5] * py + m[9]  * pz + m[13]);
            wz  += w * (m[2] * px + m[6] * py + m[10] * pz + m[14]);
            /* 对于反射+等比缩放，M 的 3x3 线性部分本身即与逆转置同向 */
            wnx += w * (m[0] * nx + m[4] * ny + m[8]  * nz);
            wny += w * (m[1] * nx + m[5] * ny + m[9]  * nz);
            wnz += w * (m[2] * nx + m[6] * ny + m[10] * nz);
        }

        float nlen = sqrtf(wnx * wnx + wny * wny + wnz * wnz);
        if (nlen > 1e-6f) {
            float inv = 1.0f / nlen;
            wnx *= inv; wny *= inv; wnz *= inv;
        } else {
            wnx = 0.0f; wny = 0.0f; wnz = 1.0f;
        }

        g_h.sk_pos[v * 3 + 0] = wx;
        g_h.sk_pos[v * 3 + 1] = wy;
        g_h.sk_pos[v * 3 + 2] = wz;
        g_h.sk_nrm[v * 3 + 0] = wnx;
        g_h.sk_nrm[v * 3 + 1] = wny;
        g_h.sk_nrm[v * 3 + 2] = wnz;

        /* 弱透视投影：Z=0 时 persp=1.0（指尖触键零视差） */
        float denom = z_cam - wz;
        if (denom < 2.0f) denom = 2.0f;
        float persp = z_cam / denom;
        float sx = cam_cx + (wx - cam_cx) * persp;
        float sy = cam_cy + (wy - cam_cy) * persp;

        g_h.proj_x[v] = (sx - scroll_wk) * inv_vis_w;
        g_h.proj_y[v] = (overlay_top_wk - sy) * inv_ov_h;
        g_h.proj_z[v] = wz;
    }

    /* 提取主题染色 RGB (0..1) */
    float tint_r = (float)((tint_argb >> 16) & 0xFF) / 255.0f;
    float tint_g = (float)((tint_argb >> 8) & 0xFF) / 255.0f;
    float tint_b = (float)(tint_argb & 0xFF) / 255.0f;

    int mat_idx = (style == 0) ? 0 : 1; /* 0 = 写实皮肤, 1 = 全息线框 */
    const uint8_t *mc = g_h.matcap[0];
    float alpha_mul = mw_clampf(opacity, 0.05f, 1.0f);

    /* 全息线框风格预计算：将左右手主题色与冷冽电光青融合，保证在白键与黑键上均有极佳辨识度 */
    float holo_base_r = tint_r * 0.48f + 0.14f;
    float holo_base_g = tint_g * 0.52f + 0.44f;
    float holo_base_b = tint_b * 0.45f + 0.55f;
    float holo_line_r = mw_clampf(tint_r * 0.55f + 0.28f, 0.0f, 1.0f);
    float holo_line_g = mw_clampf(tint_g * 0.45f + 0.62f, 0.0f, 1.0f);
    float holo_line_b = mw_clampf(tint_b * 0.35f + 0.72f, 0.0f, 1.0f);
    /* 深色半透全息玻璃内胆（确保在浅色白键上清晰立住立体轮廓，同时透出高亮按键） */
    float holo_core_r = tint_r * 0.16f + 0.03f;
    float holo_core_g = tint_g * 0.20f + 0.09f;
    float holo_core_b = tint_b * 0.24f + 0.16f;

    /* 3) Z-Buffer 三角形光栅化 */
    int W = g_h.fb_w;
    int H = g_h.fb_h;

    for (int t = 0; t < g_h.tri_count; t++) {
        uint32_t i0 = g_h.indices[t * 3 + 0];
        uint32_t i1 = g_h.indices[t * 3 + 1];
        uint32_t i2 = g_h.indices[t * 3 + 2];
        if (mirror_x) {
            uint32_t tmp = i1; i1 = i2; i2 = tmp;
        }

        float x0 = g_h.proj_x[i0], y0 = g_h.proj_y[i0], z0 = g_h.proj_z[i0];
        float x1 = g_h.proj_x[i1], y1 = g_h.proj_y[i1], z1 = g_h.proj_z[i1];
        float x2 = g_h.proj_x[i2], y2 = g_h.proj_y[i2], z2 = g_h.proj_z[i2];

        /* 屏幕坐标 Y 向下，edge_fn=(c-a)×(b-a) 与 Y 向下双重取反，朝向观察者(+Z)的 CCW 正面三角形 area > 0 */
        float area = edge_fn(x0, y0, x1, y1, x2, y2);
        if (area <= 1e-4f) continue; /* 背面剔除 + 退化三角形 */
        float inv_area = 1.0f / area;

        int min_x = (int)floorf(fminf(x0, fminf(x1, x2)));
        int max_x = (int)ceilf(fmaxf(x0, fmaxf(x1, x2)));
        int min_y = (int)floorf(fminf(y0, fminf(y1, y2)));
        int max_y = (int)ceilf(fmaxf(y0, fmaxf(y1, y2)));
        if (max_x < 0 || min_x >= W || max_y < 0 || min_y >= H) continue;
        if (min_x < 0) min_x = 0;
        if (max_x >= W) max_x = W - 1;
        if (min_y < 0) min_y = 0;
        if (max_y >= H) max_y = H - 1;

        float n0x = g_h.sk_nrm[i0 * 3 + 0], n0y = g_h.sk_nrm[i0 * 3 + 1], n0z = g_h.sk_nrm[i0 * 3 + 2];
        float n1x = g_h.sk_nrm[i1 * 3 + 0], n1y = g_h.sk_nrm[i1 * 3 + 1], n1z = g_h.sk_nrm[i1 * 3 + 2];
        float n2x = g_h.sk_nrm[i2 * 3 + 0], n2y = g_h.sk_nrm[i2 * 3 + 1], n2z = g_h.sk_nrm[i2 * 3 + 2];

        /* 解剖流向 UV（跟随五指角度、手背肌腱放射线与指节环，随骨骼形变绝不漂移） */
        float u0 = g_h.uv[i0 * 2 + 0], v0 = g_h.uv[i0 * 2 + 1], p0z = g_h.pos[i0 * 3 + 2];
        float u1 = g_h.uv[i1 * 2 + 0], v1 = g_h.uv[i1 * 2 + 1], p1z = g_h.pos[i1 * 3 + 2];
        float u2 = g_h.uv[i2 * 2 + 0], v2 = g_h.uv[i2 * 2 + 1], p2z = g_h.pos[i2 * 3 + 2];

        for (int py = min_y; py <= max_y; py++) {
            float cy = (float)py + 0.5f;
            int row_off = py * W;
            float scanline = (mat_idx == 1) ? (0.90f + 0.10f * sinf((float)py * 1.35f)) : 1.0f;
            for (int px = min_x; px <= max_x; px++) {
                float cx = (float)px + 0.5f;
                float w0 = edge_fn(x1, y1, x2, y2, cx, cy);
                if (w0 < 0.0f) continue;
                float w1 = edge_fn(x2, y2, x0, y0, cx, cy);
                if (w1 < 0.0f) continue;
                float w2 = edge_fn(x0, y0, x1, y1, cx, cy);
                if (w2 < 0.0f) continue;

                w0 *= inv_area;
                w1 *= inv_area;
                w2 *= inv_area;

                float z = w0 * z0 + w1 * z1 + w2 * z2;
                int pidx = row_off + px;
                if (z <= g_h.fb_z[pidx]) continue;
                g_h.fb_z[pidx] = z;

                /* 插值法线 */
                float nx = w0 * n0x + w1 * n1x + w2 * n2x;
                float ny = w0 * n0y + w1 * n1y + w2 * n2y;
                float nz = w0 * n0z + w1 * n1z + w2 * n2z;
                float nl = sqrtf(nx * nx + ny * ny + nz * nz);
                if (nl > 1e-5f) {
                    float inv = 1.0f / nl;
                    nx *= inv; ny *= inv; nz *= inv;
                }

                float out_r, out_g, out_b, out_a;
                if (mat_idx == 0) {
                    /* 风格 0：哑光写实皮肤 MatCap */
                    int mu = (int)((nx * 0.495f + 0.5f) * (float)(MW_MATCAP_SIZE - 1));
                    int mv = (int)((0.5f - ny * 0.495f) * (float)(MW_MATCAP_SIZE - 1));
                    if (mu < 0) mu = 0; else if (mu >= MW_MATCAP_SIZE) mu = MW_MATCAP_SIZE - 1;
                    if (mv < 0) mv = 0; else if (mv >= MW_MATCAP_SIZE) mv = MW_MATCAP_SIZE - 1;
                    int midx = (mv * MW_MATCAP_SIZE + mu) * 4;
                    float mr = (float)mc[midx + 0] / 255.0f;
                    float mg = (float)mc[midx + 1] / 255.0f;
                    float mb = (float)mc[midx + 2] / 255.0f;
                    out_r = mr * 0.94f + tint_r * mr * 0.06f;
                    out_g = mg * 0.94f + tint_g * mg * 0.06f;
                    out_b = mb * 0.94f + tint_b * mb * 0.06f;
                    out_a = alpha_mul;
                } else {
                    /* 风格 1：全息线框（Holographic Wireframe Aesthetics）
                     * 使用解剖流向 UV：纵向流线沿腕部→手背肌腱→五指走向放射延伸，横向环垂直包绕每根指节，
                     * 叠加等高地形轮廓线 + 菲涅尔霓虹边缘光 + 细微扫描线 */
                    float fu = w0 * u0 + w1 * u1 + w2 * u2;
                    float fv = w0 * v0 + w1 * v1 + w2 * v2;
                    float rz = w0 * p0z + w1 * p1z + w2 * p2z;

                    /* 1) 纵向流线（沿手指/手背走向）+ 可调的斜向“能量流”细线（直线 / 弧线 / 关闭） */
                    float du = fabsf(fu - floorf(fu + 0.5f));
                    float gz = rz * 4.40f;
                    float dz = fabsf(gz - floorf(gz + 0.5f));

                    /* 每根手指/肌腱正中主脊（u 接近 3 的倍数） */
                    float spine_d = fabsf(fu / 3.0f - floorf(fu / 3.0f + 0.5f)) * 3.0f;
                    float is_spine = 1.0f - mw_clampf((spine_d - 0.055f) / 0.085f, 0.0f, 1.0f);

                    float lu = 1.0f - mw_clampf((du - 0.038f) / 0.068f, 0.0f, 1.0f);

                    /* 斜向流线：diag_mode 0 = 直线，1 = 沿手指弯曲的弧线，2 = 关闭（极简） */
                    float ldiag = 0.0f;
                    if (diag_mode != 2) {
                        float dens = diag_density > 0.05f ? diag_density : 1.0f;
                        float warp = 0.0f;
                        if (diag_mode == 1) {
                            /* 用 fv 做相位扰动，让斜线沿手指表面弯曲成弧线 */
                            warp = 0.32f * sinf(fv * 6.2831853f * 1.25f) * dens;
                        }
                        float diag_a = (fu + fv) * dens + warp;
                        float diag_b = (fu - fv) * dens + warp;
                        float dda = fabsf(diag_a - floorf(diag_a + 0.5f));
                        float ddb = fabsf(diag_b - floorf(diag_b + 0.5f));
                        float dw = diag_width > 0.005f ? diag_width : 0.082f;
                        float dh = dw * 0.585f; /* 原 0.048 / 0.082 */
                        float lda = 1.0f - mw_clampf((dda - dh) / dw, 0.0f, 1.0f);
                        float ldb = 1.0f - mw_clampf((ddb - dh) / dw, 0.0f, 1.0f);
                        ldiag = fmaxf(lda, ldb);
                    }

                    float lz = 1.0f - mw_clampf((dz - 0.028f) / 0.062f, 0.0f, 1.0f);

                    /* 纵向流线为主、主脊更强；斜向流线亮度/粗细/密度可调；等高轮廓 + 菲涅尔边缘光兜底 */
                    float wire = fmaxf(fmaxf(lu * 0.95f, is_spine * 1.05f), ldiag * diag_strength);
                    float node = (lu * ldiag) * diag_strength; /* 斜向交叉节点微光（不再直角格点） */
                    float topo = lz * 0.42f;
                    float line_energy = mw_clampf(fmaxf(wire, topo) + node * 0.26f, 0.0f, 1.0f);

                    /* 2) 菲涅尔全息发光边缘轮廓 + 柔和立体明暗 */
                    float nzc = mw_clampf(nz, 0.0f, 1.0f);
                    float rim = powf(1.0f - nzc, 2.0f);
                    float shade = mw_clampf(0.35f + 0.65f * (nx * -0.45f + ny * 0.45f + nz * 0.77f), 0.15f, 1.0f);

                    /* 3) 合成：深色半透全息玻璃内胆 + 电光流线 + 亮白边缘高光 */
                    float glow = mw_clampf(line_energy * 0.88f + rim * 0.92f, 0.0f, 1.0f);
                    float hot = mw_clampf(node * 0.55f + is_spine * 0.22f + rim * rim * 0.52f, 0.0f, 1.0f);

                    float base_r = holo_core_r + holo_base_r * shade * 0.26f;
                    float base_g = holo_core_g + holo_base_g * shade * 0.26f;
                    float base_b = holo_core_b + holo_base_b * shade * 0.26f;

                    out_r = (base_r * (1.0f - glow) + holo_line_r * glow + hot * 0.32f) * scanline;
                    out_g = (base_g * (1.0f - glow) + holo_line_g * glow + hot * 0.36f) * scanline;
                    out_b = (base_b * (1.0f - glow) + holo_line_b * glow + hot * 0.40f) * scanline;

                    float holo_alpha = mw_clampf(0.34f + 0.58f * line_energy + 0.62f * rim, 0.0f, 0.98f);
                    out_a = mw_clampf(holo_alpha * alpha_mul, 0.0f, 1.0f);
                }

                int rgba_off = pidx * 4;
                g_h.fb_rgba[rgba_off + 0] = (uint8_t)(mw_clampf(out_r, 0.0f, 1.0f) * 255.0f);
                g_h.fb_rgba[rgba_off + 1] = (uint8_t)(mw_clampf(out_g, 0.0f, 1.0f) * 255.0f);
                g_h.fb_rgba[rgba_off + 2] = (uint8_t)(mw_clampf(out_b, 0.0f, 1.0f) * 255.0f);
                g_h.fb_rgba[rgba_off + 3] = (uint8_t)(mw_clampf(out_a, 0.0f, 1.0f) * 255.0f);
            }
        }
    }
}

MW_EXPORT const uint8_t *mw_hand3d_render(
    int width,
    int height,
    const float *pose_left,
    const float *pose_right,
    const float *cam,
    int style,
    float opacity,
    uint32_t left_argb,
    uint32_t right_argb,
    int diag_mode,
    float diag_strength,
    float diag_width,
    float diag_density) {
    if (!g_h.loaded || !cam) return NULL;
    if (!ensure_fb(width, height)) return NULL;

    size_t n = (size_t)width * (size_t)height;
    memset(g_h.fb_rgba, 0, n * 4);
    for (size_t i = 0; i < n; i++) {
        g_h.fb_z[i] = -1e9f;
    }

    if (pose_left) {
        render_one_hand(pose_left, cam, style, opacity, left_argb,
                        diag_mode, diag_strength, diag_width, diag_density);
    }
    if (pose_right) {
        render_one_hand(pose_right, cam, style, opacity, right_argb,
                        diag_mode, diag_strength, diag_width, diag_density);
    }

    return g_h.fb_rgba;
}
