# Bundled separation model

**UVR-MDX-NET-Inst_HQ_4.onnx** (MDX-Net Inst HQ 4), distributed by TRvlvr in
the Ultimate Vocal Remover public model repository. The BloomeeTunes project
owner confirmed redistribution of these weights in the application. This notice
does not assert that the weights are licensed under the BloomeeTunes license.

- Source: https://github.com/TRvlvr/model_repo/releases/tag/all_public_uvr_models
- Ultimate Vocal Remover: https://github.com/Anjok07/ultimatevocalremovergui
- Bytes: `59074342`
- SHA-256: `3c4b5b9b05090fdf238f38ba5046813982d50e2a652e9cb3324ea79720c3c9c8`

ONNX Runtime, distributed by Microsoft under the MIT license, is bundled as
1.30.0 on Android and 1.24.3 on iOS. Android defaults to CPU inference; iOS
defaults to Core ML (CPU + GPU) with a CPU fallback.
See `ONNXRUNTIME-LICENSE.txt` and `ONNXRUNTIME-THIRD-PARTY.txt`, taken from
Microsoft's release package.

Android builds also package Qualcomm's standalone QNN EP 2.9.0 and QAIRT
2.53.0 runtime for Snapdragon benchmark modes. The Android package includes
Qualcomm's `LICENSE.pdf` and `NOTICE.txt` under `assets/third_party/qualcomm-qnn/`.
