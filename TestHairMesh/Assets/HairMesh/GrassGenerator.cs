using UnityEngine;
using UnityEngine.Rendering;

[RequireComponent(typeof(MeshFilter))]
public class GrassGenerator : MonoBehaviour
{
    [Header("References")]
    [SerializeField] private ComputeShader _computeShader;
    [SerializeField] private Material      _grassMaterial;

    [Header("Grid Density")]
    [SerializeField, Range(1, 1000)] private int _grassPerRow = 8;

    [Header("Strand Shape")]
    [SerializeField] private float _grassHeight = 0.25f;
    [SerializeField] private float _grassLean   = 0.15f;

    [Header("Strand Segments")]
    [SerializeField, Range(1, 16)] private int _segmentCount = 4;

    [Header("Screen Width")]
    [SerializeField, Range(0.5f, 4f)] private float _grassMinPixels = 1.5f;

    [Header("Randomness")]
    [SerializeField] private int   _seed               = 0;
    [SerializeField] private float _positionAmplitude  = 0.02f;  // max positional jitter (world units)

    [Header("Length Variation")]
    // Scale factors applied to _grassHeight — tweakable live without a rebuild.
    [SerializeField, Range(0f, 1f)] private float _lengthMin = 0.5f;
    [SerializeField, Range(0f, 1f)] private float _lengthMax = 1.0f;

    [Header("Colours")]
    [SerializeField] private Color _baseColor = new Color(0.15f, 0.55f, 0.10f);
    [SerializeField] private Color _tipColor  = new Color(0.45f, 0.85f, 0.20f);

    private ComputeBuffer         _vertexBuffer;
    private ComputeBuffer         _indexBuffer;
    private ComputeBuffer         _outputBuffer;
    private MaterialPropertyBlock _props;
    private Bounds                _drawBounds;
    private int                   _totalBlades;
    private int                   _totalVertices;
    private bool                  _ready;

    // Parameters that require a full buffer rebuild when changed.
    // Live-tweakable params (height, lean, colors, lengthMin/Max, minPixels)
    // are pushed to the property block in UpdateProps() every frame.
    private int   _builtSeed;
    private float _builtAmplitude;
    private int   _builtGrassPerRow;
    private int   _builtSegmentCount;

    // -----------------------------------------------------------------------

    private void OnEnable()  => Build();
    private void OnDisable() => Teardown();

    private void OnValidate()
    {
        _lengthMax = Mathf.Max(_lengthMax, _lengthMin);

        if (!Application.isPlaying || !_ready) return;

        bool needsRebuild = _seed              != _builtSeed
                         || _positionAmplitude != _builtAmplitude
                         || _grassPerRow       != _builtGrassPerRow
                         || _segmentCount      != _builtSegmentCount;

        if (needsRebuild) { Teardown(); Build(); }
    }

    // -----------------------------------------------------------------------

    private void Build()
    {
        _ready = false;

        if (_computeShader == null || _grassMaterial == null)
        {
            Debug.LogWarning("GrassGenerator: assign ComputeShader and Material.", this);
            return;
        }

        Mesh mesh = GetComponent<MeshFilter>().sharedMesh;
        if (mesh == null) return;

        Vector3[] localVerts = mesh.vertices;
        int[]     indices    = mesh.triangles;
        int       triCount   = indices.Length / 3;

        var worldVerts = new Vector3[localVerts.Length];
        for (int i = 0; i < localVerts.Length; i++)
            worldVerts[i] = transform.TransformPoint(localVerts[i]);

        _vertexBuffer = new ComputeBuffer(worldVerts.Length, sizeof(float) * 3);
        _indexBuffer  = new ComputeBuffer(indices.Length,    sizeof(int));
        _vertexBuffer.SetData(worldVerts);
        _indexBuffer.SetData(indices);

        // GrassBlade = float3 base + float3 normal + float3 lean + float randLen
        //            = 10 floats = 40 bytes
        _totalBlades  = triCount * _grassPerRow * _grassPerRow;
        _outputBuffer = new ComputeBuffer(_totalBlades, sizeof(float) * 10);

        int kernel = _computeShader.FindKernel("CSMain");
        _computeShader.SetBuffer(kernel, "_InputVertices", _vertexBuffer);
        _computeShader.SetBuffer(kernel, "_InputIndices",  _indexBuffer);
        _computeShader.SetBuffer(kernel, "_OutputBlades",  _outputBuffer);
        _computeShader.SetInt("_TriangleCount",       triCount);
        _computeShader.SetInt("_GrassPerRow",         _grassPerRow);
        _computeShader.SetVector("_MeshCenter",       transform.position);
        _computeShader.SetFloat("_RandomSeed",        (float)_seed);
        _computeShader.SetFloat("_PositionAmplitude", _positionAmplitude);

        int tgX = Mathf.CeilToInt(_grassPerRow / 8.0f);
        int tgY = Mathf.CeilToInt(_grassPerRow / 8.0f);
        _computeShader.Dispatch(kernel, tgX, tgY, triCount);

        _totalVertices = _totalBlades * _segmentCount * 6;

        _props = new MaterialPropertyBlock();
        _props.SetBuffer("_GrassBlades",   _outputBuffer);
        _props.SetInteger("_SegmentCount", _segmentCount);
        UpdateProps();

        _builtSeed         = _seed;
        _builtAmplitude    = _positionAmplitude;
        _builtGrassPerRow  = _grassPerRow;
        _builtSegmentCount = _segmentCount;

        _drawBounds = new Bounds(transform.position, Vector3.one * 200f);
        _ready = true;
    }

    private void Teardown()
    {
        _ready = false;
        _vertexBuffer?.Release(); _vertexBuffer = null;
        _indexBuffer?.Release();  _indexBuffer  = null;
        _outputBuffer?.Release(); _outputBuffer = null;
    }

    // -----------------------------------------------------------------------

    private void Update()
    {
        if (!_ready) return;

        UpdateProps();

        Graphics.DrawProcedural(
            _grassMaterial,
            _drawBounds,
            MeshTopology.Triangles,
            _totalVertices,
            1,
            null,
            _props,
            ShadowCastingMode.TwoSided,
            true,
            gameObject.layer
        );
    }

    private void UpdateProps()
    {
        _props.SetFloat("_GrassHeight",    _grassHeight);
        _props.SetFloat("_GrassLean",      _grassLean);
        _props.SetFloat("_LengthMin",      _lengthMin);
        _props.SetFloat("_LengthMax",      _lengthMax);
        _props.SetFloat("_GrassMinPixels", _grassMinPixels);
        _props.SetColor("_GrassBaseColor", _baseColor);
        _props.SetColor("_GrassTipColor",  _tipColor);
    }
}
