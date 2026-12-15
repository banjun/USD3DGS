#ifndef Compatible3DGSRenderer_h
#define Compatible3DGSRenderer_h
#import <simd/simd.h>

typedef struct VertexUniforms {
    matrix_float4x4 worldFromModel;
    uint16_t shStride;
    matrix_float4x4 projection[2];
    matrix_float4x4 viewFromWorld[2];
    matrix_float4x4 viewFromModel[2];
    matrix_float4x4 modelFromView[2];
    uint32_t renderingOptions;
    float cutoffAlpha;
    bool isLinear;
} VertexUniforms;

typedef struct FragmentUniforms {
    float cutoffAlpha;// = 0 ~ 0.005;
    float sharpen;// = 0.85 ~ 1;
} FragmentUniforms;

#endif /* Compatible3DGSRenderer_h */
