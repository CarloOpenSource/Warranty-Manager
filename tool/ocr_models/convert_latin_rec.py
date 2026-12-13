import os

import paddle

base = r"C:\CarloDaten\Eigene_APPS\garantiemanager\tool\ocr_models\.cache\latin_PP-OCRv5_mobile_rec"
out = os.path.join(base, "latin_rec_paddleonnx")

paddle.disable_static()
layer = paddle.jit.load(os.path.join(base, "inference"))
paddle.onnx.export(
    layer,
    out,
    input_spec=[paddle.static.InputSpec(shape=[None, 3, 48, 320], dtype="float32", name="x")],
    opset_version=11,
)
print("exportiert:", out + ".onnx")
