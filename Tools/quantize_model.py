"""Сжимает кодер до 4 бит: python quantize_model.py <папка> <блок>.

В папке: enc.onnx (+ enc.data) — кодер fp32 из export_v2.py (репозиторий Gramjr/GigaAM-Multilingual-v2-sherpa-onnx)
с метаданными рабочего encoder.int8.onnx; base/ — рабочая модель, из неё берутся decoder, joiner и tokens.
Нужны onnx 1.24 и onnxruntime 1.32. Имя encoder.int8.onnx оставлено, чтобы приложение нашло файл.
"""
import onnx,sys,os,time
from onnxruntime.quantization.matmul_nbits_quantizer import MatMulNBitsQuantizer
S,block=sys.argv[1],int(sys.argv[2]); t=time.time()
q=MatMulNBitsQuantizer(onnx.load(S+"/enc.onnx"),bits=4,block_size=block,is_symmetric=True,accuracy_level=4)
q.process(); d=f"{S}/b{block}"; os.makedirs(d,exist_ok=True)
onnx.save(q.model.model,d+"/encoder.int8.onnx")
for f in("decoder.onnx","joiner.onnx","tokens.txt"):
    if not os.path.exists(d+"/"+f): os.link(f"{S}/base/{f}",d+"/"+f)
import collections
print(block,round(os.path.getsize(d+"/encoder.int8.onnx")/1e6),"МБ",round(time.time()-t),"с",collections.Counter(n.op_type for n in q.model.model.graph.node if n.op_type.startswith("MatMul")),[o.domain+str(o.version) for o in q.model.model.opset_import])
