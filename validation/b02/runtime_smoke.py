"""Public, non-scientific host comparison of two runtimes on the same ReLU operator."""
import time, statistics, platform, hashlib, math, importlib.metadata as md
import numpy as np
import flatbuffers
import tflite as schema
import onnx
from onnx import helper, TensorProto
import onnxruntime as ort
from ai_edge_litert.interpreter import Interpreter
SHAPE=[1,128,128,1]
x=np.random.default_rng(42).normal(size=SHAPE).astype(np.float32)
truth=np.maximum(x,0)
b=flatbuffers.Builder(1024)
def ivec(start, values):
    start(b,len(values))
    for v in reversed(values): b.PrependInt32(v)
    return b.EndVector()
def offsets(start, values):
    start(b,len(values))
    for v in reversed(values): b.PrependUOffsetTRelative(v)
    return b.EndVector()
def tensor(name):
    n=b.CreateString(name)
    shp=ivec(schema.TensorStartShapeVector,SHAPE)
    schema.TensorStart(b);schema.TensorAddShape(b,shp);schema.TensorAddType(b,schema.TensorType.FLOAT32);schema.TensorAddBuffer(b,0);schema.TensorAddName(b,n)
    return schema.TensorEnd(b)
a=tensor("input");z=tensor("output")
tensors=offsets(schema.SubGraphStartTensorsVector,[a,z])
op_in=ivec(schema.OperatorStartInputsVector,[0]);op_out=ivec(schema.OperatorStartOutputsVector,[1])
schema.OperatorStart(b);schema.OperatorAddOpcodeIndex(b,0);schema.OperatorAddInputs(b,op_in);schema.OperatorAddOutputs(b,op_out);op=schema.OperatorEnd(b)
ops=offsets(schema.SubGraphStartOperatorsVector,[op])
inputs=ivec(schema.SubGraphStartInputsVector,[0]);outputs=ivec(schema.SubGraphStartOutputsVector,[1]);name=b.CreateString("main")
schema.SubGraphStart(b);schema.SubGraphAddTensors(b,tensors);schema.SubGraphAddInputs(b,inputs);schema.SubGraphAddOutputs(b,outputs);schema.SubGraphAddOperators(b,ops);schema.SubGraphAddName(b,name);graph=schema.SubGraphEnd(b)
schema.OperatorCodeStart(b);schema.OperatorCodeAddBuiltinCode(b,schema.BuiltinOperator.RELU);schema.OperatorCodeAddDeprecatedBuiltinCode(b,schema.BuiltinOperator.RELU);schema.OperatorCodeAddVersion(b,1);code=schema.OperatorCodeEnd(b)
schema.BufferStart(b);buf=schema.BufferEnd(b)
graphs=offsets(schema.ModelStartSubgraphsVector,[graph]);codes=offsets(schema.ModelStartOperatorCodesVector,[code]);buffers=offsets(schema.ModelStartBuffersVector,[buf])
schema.ModelStart(b);schema.ModelAddVersion(b,3);schema.ModelAddOperatorCodes(b,codes);schema.ModelAddSubgraphs(b,graphs);schema.ModelAddBuffers(b,buffers);model=schema.ModelEnd(b);b.Finish(model,file_identifier=b"TFL3");lite_model=bytes(b.Output())
graph=helper.make_graph([helper.make_node("Relu",["input"],["output"])],"public_relu",[helper.make_tensor_value_info("input",TensorProto.FLOAT,SHAPE)],[helper.make_tensor_value_info("output",TensorProto.FLOAT,SHAPE)])
onnx_model=helper.make_model(graph,opset_imports=[helper.make_opsetid("",17)],ir_version=9)
onnx.checker.check_model(onnx_model)
onnx_bytes=onnx_model.SerializeToString()
def now():return time.perf_counter_ns()
t=now();lite=Interpreter(model_content=lite_model,num_threads=1);lite.allocate_tensors();lite_start=(now()-t)/1e6
opts=ort.SessionOptions();opts.intra_op_num_threads=1;opts.inter_op_num_threads=1
t=now();session=ort.InferenceSession(onnx_bytes,sess_options=opts,providers=["CPUExecutionProvider"]);ort_start=(now()-t)/1e6
ii=lite.get_input_details()[0]["index"];oi=lite.get_output_details()[0]["index"]
def run_lite():lite.set_tensor(ii,x);lite.invoke();return lite.get_tensor(oi)
def run_ort():return session.run(["output"],{"input":x})[0]
print("Host:",platform.platform(),platform.machine(),flush=True)
for pkg in ["ai-edge-litert","onnxruntime","onnx","tflite","flatbuffers","numpy"]:print("Version:",pkg,md.version(pkg))
for name,fn,model,start in [("LiteRT",run_lite,lite_model,lite_start),("ONNX Runtime",run_ort,onnx_bytes,ort_start)]:
    for _ in range(10):np.testing.assert_array_equal(fn(),truth)
    ms=[]
    for _ in range(100):
        t=now();result=fn();ms.append((now()-t)/1e6);np.testing.assert_array_equal(result,truth)
    ms.sort()
    print(f"{name}: exact ReLU agreement, p50={statistics.median(ms):.6f} ms, p95={ms[math.ceil(.95*len(ms))-1]:.6f} ms, session_start={start:.3f} ms, bytes={len(model)}, sha256={hashlib.sha256(model).hexdigest()}")
print("Scope: one synthetic CPU operator; includes input/output copy overhead; no GPU, delegate, mobile, scientific, power or thermal conclusions.")
