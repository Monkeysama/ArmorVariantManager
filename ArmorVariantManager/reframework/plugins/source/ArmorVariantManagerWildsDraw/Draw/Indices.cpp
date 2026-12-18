#define CINTERFACE
#include <windows.h>
#include <d3d12.h>
#include <cstdio>
#include <cstddef>
#define ITEM(i, m) fprintf(f, "constexpr unsigned idx" #m "=%zu;\n", offsetof(i##Vtbl, m) / sizeof(void *))
int wmain(int argc, wchar_t **argv) {
    if (argc != 2)
        return 2;
    auto f = _wfopen(argv[1], L"wb");
    if (!f)
        return 1;
    ITEM(ID3D12GraphicsCommandList, Reset);
    ITEM(ID3D12GraphicsCommandList, DrawIndexedInstanced);
    ITEM(ID3D12GraphicsCommandList, DrawInstanced);
    ITEM(ID3D12GraphicsCommandList, IASetVertexBuffers);
    ITEM(ID3D12GraphicsCommandList, IASetIndexBuffer);
    ITEM(ID3D12GraphicsCommandList, SetPipelineState);
    ITEM(ID3D12GraphicsCommandList, ExecuteIndirect);
    ITEM(ID3D12GraphicsCommandList, SetGraphicsRootSignature);
    ITEM(ID3D12GraphicsCommandList, SetGraphicsRoot32BitConstant);
    ITEM(ID3D12GraphicsCommandList, SetGraphicsRoot32BitConstants);
    ITEM(ID3D12GraphicsCommandList, SetGraphicsRootConstantBufferView);
    ITEM(ID3D12GraphicsCommandList, SetGraphicsRootDescriptorTable);
    ITEM(ID3D12GraphicsCommandList, SetGraphicsRootShaderResourceView);
    ITEM(ID3D12GraphicsCommandList, OMSetRenderTargets);
    ITEM(ID3D12GraphicsCommandList, IASetPrimitiveTopology);
    ITEM(ID3D12Device2, CreateGraphicsPipelineState);
    ITEM(ID3D12Device2, CreatePipelineState);
    ITEM(ID3D12Device2, CreateRootSignature);
    ITEM(ID3D12PipelineLibrary1, LoadGraphicsPipeline);
    ITEM(ID3D12PipelineLibrary1, LoadPipeline);
    ITEM(ID3D12Device3, EnqueueMakeResident);
    ITEM(ID3D12CommandQueue, ExecuteCommandLists);
    ITEM(ID3D12Device, CreateCommandSignature);
    return fclose(f);
}
