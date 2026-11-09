using namespace metal;
#include <metal_stdlib>

struct VertexUniforms {
    float4x4 originFromModel;
    float4x4 viewFromOrigin[2];
    float4x4 projectionFromView[2];
    uint circleCount;
    uint circleSegments;
    float circleRadius;
};

struct VertexOut {
    float4 position [[position]];
    uint iid [[flat]];
    uint aid [[render_target_array_index]];
};

struct FragmentUniforms {
    uint shStride;
};

[[vertex]] VertexOut PointCloudRenderer_vertexShader(uint vid [[vertex_id]],
                                                     uint iid [[instance_id]],
                                                     ushort aid [[amplification_id]],
                                                     device const VertexUniforms &uniforms [[buffer(0)]],
                                                     device const packed_float3 *positions [[buffer(1)]])
{
    // make .triangleStrip for circle from instance position
    auto offset = float2(0);
    if (vid % 2 == 1) {
        auto angle = 2 * 3.14159 * float((vid - 1) / 2) / float(uniforms.circleSegments);
        offset = float2(cos(angle), sin(angle));
    }

    // projection, with adding circle offset
    auto posInWorld = uniforms.originFromModel * float4(float3(positions[iid]), 1);
    auto posInView = uniforms.viewFromOrigin[aid] * posInWorld;
    posInView.xy += uniforms.circleRadius * offset;
    auto posInProjection = uniforms.projectionFromView[aid] * posInView;

    return {
        .position = posInProjection,
        .iid = iid,
        .aid = aid,
    };
}

[[fragment]] half4 PointCloudRenderer_fragmentShader(VertexOut in [[stage_in]],
                                                     device const FragmentUniforms &uniforms [[buffer(0)]],
                                                     device const float *opacities [[buffer(2)]],
                                                     device const packed_float3 *shCoeffs [[buffer(3)]])
{
    const auto shc0 = 0.28209479f;
    auto sh0 = shCoeffs[in.iid * uniforms.shStride];
    auto rgb = shc0 * sh0 + 0.5;
    auto a = opacities[in.iid];
    return half4(float4(rgb * a, a));
}
