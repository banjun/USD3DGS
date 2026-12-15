#include <metal_stdlib>
using namespace metal;
#include "Compatible3DGSRenderer.h"

constant bool isBackToFront [[function_constant(0)]]; // supports back-to-front blending, and, front-to-back blending
constant bool supports_render_target_array_index [[function_constant(1)]];

struct VertexOut {
    float4 position [[position]];
    uint aid [[render_target_array_index, function_constant(supports_render_target_array_index)]];
    float4 color;
    float2 uv;
};

inline float3 shColor(float3 dir, constant packed_float3 *shs, constant uint32_t &renderingOptions) {
    const auto SH_C0 = 0.28209479177387814f;
    const auto SH_C1 = 0.4886025119029199f;
    const auto SH_C2_0 = 1.0925484305920792f;
    const auto SH_C2_1 = -1.0925484305920792f;
    const auto SH_C2_2 = 0.31539156525252005f;
    const auto SH_C2_3 = -1.0925484305920792f;
    const auto SH_C2_4 = 0.5462742152960396f;
    const auto SH_C3_0 = -0.5900435899266435f;
    const auto SH_C3_1 = 2.890611442640554f;
    const auto SH_C3_2 = -0.4570457994644658f;
    const auto SH_C3_3 = 0.3731763325901154f;
    const auto SH_C3_4 = -0.4570457994644658f;
    const auto SH_C3_5 = 1.445305721320277f;
    const auto SH_C3_6 = -0.5900435899266435f;
    auto x = dir.x;
    auto y = dir.y;
    auto z = dir.z;
    auto color = float3(0);
    if (renderingOptions & (1 << 0)) {
        color += SH_C0 * shs[0];
    }
    if (renderingOptions & (1 << 1)) {
        color += SH_C1 * (-y * shs[1] + z * shs[2] - x * shs[3]);
    }
    auto xx = x * x, yy = y * y, zz = z * z;
    auto xy = x * y, yz = y * z, xz = x * z;
    if (renderingOptions & (1 << 2)) {
        color += ((SH_C2_0 * xy) * shs[4] +
                  (SH_C2_1 * yz) * shs[5] +
                  (SH_C2_2 * (2.0f * zz - xx - yy)) * shs[6] +
                  (SH_C2_3 * xz) * shs[7] +
                  (SH_C2_4 * (xx - yy)) * shs[8]
                  );
    }
    if (renderingOptions & (1 << 3)) {
        color += ((SH_C3_0 * y * (3.0f * xx - yy)) * shs[9] +
                  (SH_C3_1 * xy * z) * shs[10] +
                  (SH_C3_2 * y * (4.0f * zz - xx - yy)) * shs[11] +
                  (SH_C3_3 * z * (2.0f * zz - 3.0f * xx - 3.0f * yy)) * shs[12] +
                  (SH_C3_4 * x * (4.0f * zz - xx - yy)) * shs[13] +
                  (SH_C3_5 * z * (xx - yy)) * shs[14] +
                  (SH_C3_6 * x * (xx - 3.0f * yy)) * shs[15]
                  );
    }
    return max(color + 0.5f, 0.0f);
}

[[vertex]] VertexOut Compatible3DGSRenderer_vertexShader(uint vid [[vertex_id]],
                                                         uint iid [[instance_id]],
                                                         uint aid [[amplification_id]],
                                                         constant VertexUniforms &uniforms [[buffer(0)]],
                                                         constant packed_float3 *positions [[buffer(1)]],
                                                         constant float3x3 *sigmaModels [[buffer(2)]],
                                                         constant packed_float3 *shs [[buffer(3)]],
                                                         constant float *opacities [[buffer(4)]],
                                                         constant uint *sortedIndices [[buffer(5)]])
{
    // for 1 instance, use 4 vertices from quad
    // it could be processed in mesh shader
    const float2 quadVertices[] = {
        float2(-1, -1),
        float2(+1, -1),
        float2(-1, +1),
        float2(+1, +1),
    };
    auto quadPos = quadVertices[vid];
    auto siid = sortedIndices[iid];
    auto position = positions[siid];
    auto shStart = shs + siid * uniforms.shStride;
    auto opacity = opacities[siid];
    auto SigmaModel = sigmaModels[siid];

    auto WorldFromModel = uniforms.worldFromModel;
    auto WorldFromModel3x3 = float3x3(WorldFromModel[0].xyz, WorldFromModel[1].xyz, WorldFromModel[2].xyz);
    auto P = uniforms.projection[aid];
    auto ViewFromWorld = uniforms.viewFromWorld[aid];
    auto ViewFromWorld3x3 = float3x3(ViewFromWorld[0].xyz, ViewFromWorld[1].xyz, ViewFromWorld[2].xyz);
    auto ViewFromModel = uniforms.viewFromModel[aid];
    auto ModelFromView = uniforms.modelFromView[aid];

    // In 3DGS paper: Gaussian G(x) = exp(-0.5 * x^t * Sigma^-1 * x)
    // where Sigma = RSS^TR^T, x is gaussian-centered coord
//    auto q = rotations[iid]; // PLY: rot = (w, x, y, z)
//    auto R = quaternionToMatrix(float4(q[1], q[2], q[3], q[0]));
//    auto s = exp(scales[iid]);
//    auto S = float3x3(float3(s[0], 0, 0), float3(0, s[1], 0), float3(0, 0, s[2]));
//    auto SigmaModel = R * S * S * transpose(R); // Sigma = SigmaModel, as R and S is in Model space
    auto SigmaWorld = WorldFromModel3x3 * SigmaModel * transpose(WorldFromModel3x3);
    // ↑ view (camera) independent, can be pre-calculated in cpu
    // ↓ view (camera) dependant
    auto SigmaCam = ViewFromWorld3x3 * SigmaWorld * transpose(ViewFromWorld3x3);

    // gaussian center in camera space
    auto viewCenter = ViewFromModel * float4(position, 1);
    auto t = viewCenter.xyz; // t = gaussian center in camera space
    // early cut when t is too near or back of camera
    if (t.z >= -0.05f) {
        VertexOut out;
        out.position = float4(NAN, NAN, NAN, NAN); // discard
        out.aid = aid;
        return out;
    }

    // Jacobian J (EWA Splatting / Kerbl et al. 2023)
    // camera forward = -z
    // J = [ ∂u/∂x    0  ∂u/∂z ]
    //     [ 0    ∂v/∂y  ∂v/∂z ]
    // where:
    // J00 = ∂u/∂x = fx / (-z)
    // J02 = ∂u/∂z = fx * x / z²
    // J11 = ∂v/∂y = fy / (-z)
    // J12 = ∂v/∂z = fy * y / z²
    // NDC u = fx(x / -z) where fx = P[0][0]
    // NDC v = fy(y / -z) where fy = P[1][1]
    auto invZ = 1.0f / (-t.z);
    auto invZ2 = 1.0f / (t.z * t.z);
    auto J00 = P[0][0] * invZ;
    auto J02 = P[0][0] * t.x * invZ2;
    auto J11 = P[1][1] * invZ;
    auto J12 = P[1][1] * t.y * invZ2;
    // project the camera-space covariance into 2D.
    // Sigma2D = J * SigmaCam * J^T = [ a b ]
    //                                [ b c ]
    auto s00 = SigmaCam[0][0];
    auto s01 = SigmaCam[1][0];
    auto s02 = SigmaCam[2][0];
    auto s11 = SigmaCam[1][1];
    auto s12 = SigmaCam[2][1];
    auto s22 = SigmaCam[2][2];
    // a: variance along NDC x
    // b: covariance between NDC x and y
    // c: variance along NDC y
    auto a = J00 * J00 * s00 + 2.0f * J00 * J02 * s02 + J02 * J02 * s22;
    auto c = J11 * J11 * s11 + 2.0f * J11 * J12 * s12 + J12 * J12 * s22;
    auto b = J00 * J11 * s01 + J00 * J12 * s02 + J02 * J11 * s12 + J02 * J12 * s22;

    // 3DGS: apply a low-pass filter in screen space.
    // The original implementation uses 0.3f.
    // in this use NDC space and hardcoded very small value
    auto filterVal = 2e-8f; // 2e-6f;
    a += filterVal;
    c += filterVal;

    // eigen decomposition formula
    auto mid = 0.5f * (a + c);
    auto term = 0.5f * (a - c);
    auto disc = term * term + b * b;
    auto radius = sqrt(max(0.0f, disc));
    auto lambda1 = mid + radius;
    auto lambda2 = max(0.0f, mid - radius);
    // max eigen value lambda1, primary axis unit vector u1
    float2 u1;
    if (abs(b) < 1e-7f) {
        u1 = (a >= c) ? float2(1.0f, 0.0f) : float2(0.0f, 1.0f);
    } else {
        u1 = normalize(float2(b, lambda1 - a));
    }
    auto u2 = float2(-u1.y, u1.x); // diagonal to u1
    // Determine the radius where Gaussian alpha falls below cutoffAlpha.
    // alpha = alpha0 * exp(-d^2 / 2)
    auto alpha0 = opacity;
    if (!uniforms.isLinear) {
        alpha0 = 1.0f / (1.0f + exp(-opacity));
    }
    auto cutoffRadius = sqrt(max(0.0f, -2.0f * log(uniforms.cutoffAlpha / alpha0)));
    // Never exceed the original 3-sigma extent.
    auto extent = min(3.0f, cutoffRadius);
    // axis = extent * sigma * u
    auto axis1 = extent * sqrt(lambda1) * u1;
    auto axis2 = extent * sqrt(lambda2) * u2;

    // clamp too large splat
    auto maxExtent = 2.0f;
    auto len1 = length(axis1);
    auto len2 = length(axis2);
    if (len1 > maxExtent) axis1 *= (maxExtent / len1);
    if (len2 > maxExtent) axis2 *= (maxExtent / len2);

    // quad delta from gaussian center
    auto pClip = P * viewCenter;
    auto deltaNdc = quadPos.x * axis1 + quadPos.y * axis2;
    auto quadClip = float4(pClip.xy + deltaNdc * pClip.w, pClip.z, pClip.w);

    // diffuse & Spherical Harmonics colors
    auto dir = -normalize(ModelFromView[3].xyz - position);
    auto rgbLinear = shColor(dir, shStart, uniforms.renderingOptions);

    return VertexOut {
        .position = quadClip,
        .aid = aid,
        .uv = quadPos * extent,
        .color = float4(rgbLinear, alpha0),
    };
}

inline half4 fragment3dgs(VertexOut in [[stage_in]],
                          constant FragmentUniforms &uniforms)
{
    // debug: uv check
    // return half4(half3((half2(in.uv) / half2(3) + half2(1)) / half2(2), 0), 1);

    // mahalanobis distance in.uv [-3, +3] (3-sigma)
    auto mahalanobisSq = dot(in.uv, in.uv);
    if (mahalanobisSq > 9) {
        return half4(0); // GPU become slow if there's even 1 discard_fragment call
    }

    auto gaussian = exp(-0.5 * mahalanobisSq);
    auto sharpen = uniforms.sharpen;
    auto a = pow(in.color.a * gaussian, sharpen);
    // cutoff is more efficient in vertex, as fragment shader overdraw is a bottleneck
//    if (a < uniforms.cutoffAlpha) {
//        return half4(0);
//    }

    // pre-multiplied source over or destination over
    return half4(half3(in.color.rgb) * half(a), half(a));
}
[[fragment]] half4 Compatible3DGSRenderer_fragmentShaderDevice(VertexOut in [[stage_in]],
                                                               half4 currentColor [[color(0)]], // [[color(0)]] is not supported in Simulator
                                                               constant FragmentUniforms &uniforms [[buffer(0)]])
{
    auto currentAlpha = currentColor.a;
    // early discard for back-to-front blending
    if (!isBackToFront) {
        if (currentAlpha > 0.99f) { // almost no change with this early cut, so we can prefer accuracy with no cost
            // discard_fragment();  // GPU become slow if there's even 1 discard_fragment call
            return half4(0, 0, 0, 1); // force a=1, as we consider this pixel is already fully opaque.
        }
    }
    return fragment3dgs(in, uniforms);
}
[[fragment]] half4 Compatible3DGSRenderer_fragmentShaderSim(VertexOut in [[stage_in]],
                                                            constant FragmentUniforms &uniforms [[buffer(0)]])
{
    return fragment3dgs(in, uniforms);
}
