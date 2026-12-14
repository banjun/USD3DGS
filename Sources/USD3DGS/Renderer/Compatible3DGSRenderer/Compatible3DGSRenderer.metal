using namespace metal;
#include <metal_stdlib>

constant bool supports_render_target_array_index [[function_constant(0)]];

struct VertexUniforms {
    float4x4 originFromModel;
    float4x4 modelFromOrigin;
    float4x4 viewFromOrigin[2];
    float4x4 originFromView[2];
    float4x4 projectionFromView[2];
    uint circleSegments;
    float circleRadius;
    bool isScaleAndRotationEnabled;
};

struct FragmentIn {
    float4 position [[position]];
    uint index [[flat]];
};
struct VertexOut {
    FragmentIn value;
    uint aid [[render_target_array_index, function_constant(supports_render_target_array_index)]];
};

struct FragmentUniforms {
    uint shStride;
};

static float3 rotate(float3 dir, float4 q) {
    float3 t = 2.0 * cross(q.yzw, dir);
    return dir + q.x * t + cross(q.yzw, t);
}

[[vertex]] VertexOut Compatible3DGSRenderer_vertexShader(uint vid [[vertex_id]],
                                                         uint iid [[instance_id]],
                                                         ushort aid [[amplification_id]],
                                                         device const VertexUniforms &uniforms [[buffer(0)]],
                                                         device const packed_float3 *positions [[buffer(1)]],
                                                         device const uint *indices[[buffer(2)]],
                                                         device const packed_float3 *scales [[buffer(3)]],
                                                         device const float4 *rotations [[buffer(4)]])
{
    auto index = indices[iid];

    // make .triangleStrip for circle from instance position
    auto offset = float2(0);
    if (vid % 2 == 1) {
        auto angle = 2 * 3.14159 * float((vid - 1) / 2) / float(uniforms.circleSegments);
        offset = float2(cos(angle), sin(angle));
    }

    // projection, with adding circle offset
    auto viewFromModel = uniforms.viewFromOrigin[aid] * uniforms.originFromModel;
    auto modelFromView = uniforms.modelFromOrigin * uniforms.originFromView[aid];
    auto posInView = viewFromModel * float4(positions[index], 1);

    auto offsetInView = uniforms.circleRadius * offset;
    if (uniforms.isScaleAndRotationEnabled) {
        auto offsetInModel = rotate(scales[index] * (modelFromView * float4(float3(offsetInView, 0), 0)).xyz, rotations[index]);
        posInView += viewFromModel * float4(offsetInModel, 0);
    } else {
        posInView.xy += offsetInView;
    }
    auto posInProjection = uniforms.projectionFromView[aid] * posInView;

    return {
        .value = {
            .position = posInProjection,
            .index = index,
        },
        .aid = aid,
    };
}

[[fragment]] half4 Compatible3DGSRenderer_fragmentShader(FragmentIn in [[stage_in]],
                                                         device const FragmentUniforms &uniforms [[buffer(0)]],
                                                         device const float *opacities [[buffer(2)]],
                                                         device const packed_float3 *shCoeffs [[buffer(3)]])
{
    const auto shc0 = 0.28209479f;
    auto sh0 = shCoeffs[in.index * uniforms.shStride];
    auto rgb = shc0 * sh0 + 0.5;
    rgb = float3(rgb.b, rgb.g, rgb.r);
    auto a = opacities[in.index];
    return half4(float4(rgb * a, a));
}
