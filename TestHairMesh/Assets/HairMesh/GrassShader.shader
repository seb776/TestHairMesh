Shader "Custom/GrassShader"
{
    Properties
    {
        _GrassBaseColor ("Base Color",      Color) = (0.15, 0.55, 0.1, 1)
        _GrassTipColor  ("Tip Color",       Color) = (0.45, 0.85, 0.2, 1)
        _GrassHeight    ("Blade Height",    Float) = 0.25
        _GrassLean      ("Tip Lean",        Float) = 0.15
        _LengthMin      ("Length Min",      Float) = 0.5
        _LengthMax      ("Length Max",      Float) = 1.0
        _GrassMinPixels ("Min Pixel Width", Float) = 1.5
    }

    SubShader
    {
        Tags
        {
            "RenderType"     = "Opaque"
            "RenderPipeline" = "UniversalPipeline"
            "Queue"          = "Geometry"
        }

        // ====================================================================
        // Pass 1 — Forward Lit + Shadow Receiving
        // ====================================================================
        Pass
        {
            Name "ForwardLit"
            Tags { "LightMode" = "UniversalForward" }
            Cull Off

            HLSLPROGRAM
            #pragma vertex   vert
            #pragma fragment frag

            // Shadow-receiving variants
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
            #pragma multi_compile _ _SHADOWS_SOFT
            #pragma multi_compile_fragment _ _ADDITIONAL_LIGHTS_VERTEX _ADDITIONAL_LIGHTS

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

            // ----------------------------------------------------------------

            struct GrassBlade
            {
                float3 base;
                float3 normal;
                float3 lean;
                float  randLen;
            };

            StructuredBuffer<GrassBlade> _GrassBlades;

            int    _SegmentCount;
            float  _GrassHeight;
            float  _GrassLean;
            float  _LengthMin;
            float  _LengthMax;
            float  _GrassMinPixels;
            float4 _GrassBaseColor;
            float4 _GrassTipColor;

            float3 BezierPos(float3 P0, float3 P1, float3 P2, float t)
            {
                float it = 1.0 - t;
                return it * it * P0 + 2.0 * it * t * P1 + t * t * P2;
            }

            float3 BezierTangentRaw(float3 P0, float3 P1, float3 P2, float t)
            {
                return 2.0 * (1.0 - t) * (P1 - P0) + 2.0 * t * (P2 - P1);
            }

            // ----------------------------------------------------------------

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float3 positionWS : TEXCOORD0;  // world pos for shadow coord
                float2 uv         : TEXCOORD1;  // x: side   y: t along strand
                float3 normalWS   : TEXCOORD2;  // tangent direction for lighting
            };

            Varyings vert(uint vertexID : SV_VertexID)
            {
                uint vertsPerBlade = (uint)_SegmentCount * 6u;
                uint bladeIdx      = vertexID / vertsPerBlade;
                uint localIdx      = vertexID % vertsPerBlade;
                uint segIdx        = localIdx / 6u;
                uint vtxInSeg      = localIdx % 6u;

                GrassBlade blade = _GrassBlades[bladeIdx];

                if (dot(blade.normal, blade.normal) < 0.0001)
                {
                    Varyings o;
                    o.positionCS = float4(2, 2, 2, 1);
                    o.positionWS = float3(0, 0, 0);
                    o.uv         = float2(0, 0);
                    o.normalWS   = float3(0, 1, 0);
                    return o;
                }

                float heightScale  = lerp(_LengthMin, _LengthMax, blade.randLen);
                float actualHeight = _GrassHeight * heightScale;

                float tStart = (float)segIdx        / (float)_SegmentCount;
                float tEnd   = (float)(segIdx + 1u) / (float)_SegmentCount;

                bool isTop   = (vtxInSeg == 2u || vtxInSeg == 3u || vtxInSeg == 5u);
                bool isRight = (vtxInSeg == 1u || vtxInSeg == 4u || vtxInSeg == 5u);

                float t    = isTop  ? tEnd  : tStart;
                float side = isRight ?  1.0 : -1.0;

                float3 P0 = blade.base;
                float3 P1 = blade.base + blade.normal * actualHeight;
                float3 P2 = blade.base + blade.normal * actualHeight * 0.7
                          + blade.lean * _GrassLean * heightScale;

                float3 curvePoint = BezierPos(P0, P1, P2, t);
                float3 tangentRaw = BezierTangentRaw(P0, P1, P2, t);
                float  tLen       = length(tangentRaw);
                float3 tangent    = tLen > 0.001 ? tangentRaw / tLen : blade.normal;

                // Camera-facing right vector
                float3 toCamera = _WorldSpaceCameraPos - curvePoint;
                float3 rv       = cross(tangent, normalize(toCamera));
                float  rvLen    = length(rv);
                float3 right    = rvLen > 0.001
                                ? rv / rvLen
                                : normalize(cross(tangent, float3(0, 1, 0)));

                float dist          = length(toCamera);
                float onePixelWorld = (2.0 * dist)
                                    / max(abs(UNITY_MATRIX_P[1][1]) * _ScreenParams.y, 1.0);
                float halfWidth     = onePixelWorld * _GrassMinPixels * 0.5;

                float3 pos = curvePoint + right * side * halfWidth;

                Varyings o;
                o.positionCS = TransformWorldToHClip(pos);
                o.positionWS = pos;
                o.uv         = float2(isRight ? 1.0 : 0.0, t);
                o.normalWS   = tangent;
                return o;
            }

            half4 frag(Varyings i) : SV_Target
            {
                half4 col = lerp(_GrassBaseColor, _GrassTipColor, i.uv.y);

                #if defined(_MAIN_LIGHT_SHADOWS) || defined(_MAIN_LIGHT_SHADOWS_CASCADE) || defined(_MAIN_LIGHT_SHADOWS_SCREEN)
                    float4 shadowCoord = TransformWorldToShadowCoord(i.positionWS);
                    Light  mainLight   = GetMainLight(shadowCoord);
                #else
                    Light  mainLight   = GetMainLight();
                #endif

                float NdotL = saturate(dot(normalize(i.normalWS), mainLight.direction));
                // Ambient + diffuse, attenuated by shadow (0 = full shadow, 1 = lit)
                col.rgb *= 0.3 + 0.7 * NdotL * mainLight.shadowAttenuation;

                return col;
            }
            ENDHLSL
        }

        // ====================================================================
        // Pass 2 — Shadow Caster
        // ====================================================================
        Pass
        {
            Name "ShadowCaster"
            Tags { "LightMode" = "ShadowCaster" }

            ZWrite    On
            ZTest     LEqual
            ColorMask 0
            Cull      Off

            HLSLPROGRAM
            #pragma vertex   vert
            #pragma fragment frag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl"
            // Shadows.hlsl declares _ShadowBias (float4: xy = depth bias, normal bias)

            // ----------------------------------------------------------------

            struct GrassBlade
            {
                float3 base;
                float3 normal;
                float3 lean;
                float  randLen;
            };

            StructuredBuffer<GrassBlade> _GrassBlades;

            int   _SegmentCount;
            float _GrassHeight;
            float _GrassLean;
            float _LengthMin;
            float _LengthMax;

            // Set by URP before each shadow caster draw call
            float3 _LightDirection;

            float3 BezierPos(float3 P0, float3 P1, float3 P2, float t)
            {
                float it = 1.0 - t;
                return it * it * P0 + 2.0 * it * t * P1 + t * t * P2;
            }

            float3 BezierTangentRaw(float3 P0, float3 P1, float3 P2, float t)
            {
                return 2.0 * (1.0 - t) * (P1 - P0) + 2.0 * t * (P2 - P1);
            }

            // URP-compatible shadow bias (mirrors ShadowCasterPass.hlsl logic)
            float3 ApplyShadowBiasWS(float3 posWS, float3 normalWS, float3 lightDir)
            {
                float invNdotL = 1.0 - saturate(dot(lightDir, normalWS));
                posWS += lightDir  * _ShadowBias.x;
                posWS += normalWS  * (invNdotL * _ShadowBias.y);
                return posWS;
            }

            // ----------------------------------------------------------------

            struct ShadowVaryings
            {
                float4 positionCS : SV_POSITION;
            };

            ShadowVaryings vert(uint vertexID : SV_VertexID)
            {
                uint vertsPerBlade = (uint)_SegmentCount * 6u;
                uint bladeIdx      = vertexID / vertsPerBlade;
                uint localIdx      = vertexID % vertsPerBlade;
                uint segIdx        = localIdx / 6u;
                uint vtxInSeg      = localIdx % 6u;

                GrassBlade blade = _GrassBlades[bladeIdx];

                ShadowVaryings o;

                if (dot(blade.normal, blade.normal) < 0.0001)
                {
                    o.positionCS = float4(2, 2, 2, 1); // outside clip space
                    return o;
                }

                float heightScale  = lerp(_LengthMin, _LengthMax, blade.randLen);
                float actualHeight = _GrassHeight * heightScale;

                float tStart = (float)segIdx        / (float)_SegmentCount;
                float tEnd   = (float)(segIdx + 1u) / (float)_SegmentCount;

                bool isTop   = (vtxInSeg == 2u || vtxInSeg == 3u || vtxInSeg == 5u);
                bool isRight = (vtxInSeg == 1u || vtxInSeg == 4u || vtxInSeg == 5u);

                float t    = isTop  ? tEnd  : tStart;
                float side = isRight ?  1.0 : -1.0;

                float3 P0 = blade.base;
                float3 P1 = blade.base + blade.normal * actualHeight;
                float3 P2 = blade.base + blade.normal * actualHeight * 0.7
                          + blade.lean * _GrassLean * heightScale;

                float3 curvePoint = BezierPos(P0, P1, P2, t);
                float3 tangentRaw = BezierTangentRaw(P0, P1, P2, t);
                float  tLen       = length(tangentRaw);
                float3 tangent    = tLen > 0.001 ? tangentRaw / tLen : blade.normal;

                // Stable right vector that faces the light rather than the camera,
                // so the ribbon casts a visible shadow regardless of view direction.
                float3 rv    = cross(tangent, _LightDirection);
                float  rvLen = length(rv);
                float3 right = rvLen > 0.001
                             ? rv / rvLen
                             : normalize(cross(tangent, blade.lean));

                // Slight width exaggeration so thin strands cast a visible shadow
                float halfWidth = actualHeight * 0.04;
                float3 pos      = curvePoint + right * side * halfWidth;

                // Apply URP depth + normal bias, then to clip space
                float3 biasedPos = ApplyShadowBiasWS(pos, tangent, _LightDirection);
                o.positionCS = TransformWorldToHClip(biasedPos);

                // Clamp to near plane to prevent shadow acne from back faces
                #if UNITY_REVERSED_Z
                    o.positionCS.z = min(o.positionCS.z, UNITY_NEAR_CLIP_VALUE);
                #else
                    o.positionCS.z = max(o.positionCS.z, UNITY_NEAR_CLIP_VALUE);
                #endif

                return o;
            }

            half4 frag(ShadowVaryings i) : SV_Target { return 0; }
            ENDHLSL
        }
    }
}
