"""Run the actual Danish decoder primitives via the Swift interpreter. No model or app build."""
from pathlib import Path
import subprocess

source = (Path(__file__).resolve().parents[1] / "Dependencies/ClonedVoiceRuntime/Sources/ChatterboxCoreML/RoestBackend.swift").read_text(encoding="utf-8")
code = r"""
import Foundation
enum ChatterboxError: Error { case shapeMismatch(String) }
let CblasRowMajor = 0, CblasTrans = 1, CblasNoTrans = 2
// Scalar substitute for Accelerate so the exact strides and projection orientation are tested on Linux.
func cblas_sgemv(_ layout:Int,_ mode:Int,_ rows:Int32,_ cols:Int32,_ a:Float,_ matrix:UnsafePointer<Float>,_ stride:Int32,_ x:UnsafePointer<Float>,_ dx:Int,_ b:Float,_ y:UnsafeMutablePointer<Float>,_ dy:Int) {
    let trans = mode == CblasTrans
    for i in 0..<Int(trans ? cols : rows) {
        var sum:Float = 0
        for j in 0..<Int(trans ? rows : cols) {
            sum += matrix[(trans ? j : i)*Int(stride)+(trans ? i : j)] * x[j*dx]
        }
        y[i*dy] = b*y[i*dy]+a*sum
    }
}
"""
code += source[source.index("private struct DanishWeights"):source.index("    init(_ url:URL, multi:Bool)")]
code += source[source.index("    func row("):source.index("struct RoestBackend:")]
code += r"""
func exercise() throws {
    let raw:[Float] = [1,2,3,4,5,6,7,8]
    let w = DanishWeights(data:raw.withUnsafeBytes {Data($0)}, offsets:["m.weight":0..<24,"m.bias":24..<32])
    let output = try w.project([1,2,3],"m",2,bias:true)
    precondition(output == [21,40])
    let transposed = try w.project([1,2],"m",3,transpose:true)
    precondition(transposed == [9,12,15])
    do { _ = try w.row("m.weight",2,3); fatalError() } catch ChatterboxError.shapeMismatch {}
    var attention = DanishAttention()
    let zeros = [Float](repeating:0,count:1024)
    let v = (0..<1024).map { Float($0) }
    precondition(attention.apply(zeros,zeros,v,rotary:false) == v)
    let second = attention.apply(zeros,zeros,zeros,rotary:false)
    precondition(second == v.map { $0/2 })
    var rotated = v
    DanishAttention.rotate(&rotated,at:0)
    precondition(rotated == v)
    DanishAttention.rotate(&rotated,at:13)
    for i in 0..<16 {
        let start = i*64
        let a = v[start..<start+64].reduce(Float.zero) { $0+$1*$1 }
        let b = rotated[start..<start+64].reduce(Float.zero) { $0+$1*$1 }
        precondition(abs(a-b)/a < 0.00001)
    }
    print("PASS Røst · row bounds, projection, transpose, bias, 16 attention heads, cached values, rotary positions")
}
try exercise()
"""
def check_headers(directory):
    import json
    from math import prod
    for multi, stem, size in [(False,"t3_turbo_v1",1915480052),(True,"t3_mtl23ls_v2",2143989752)]:
        header = json.loads((directory / (stem + ".json")).read_text())
        end = 0
        for key,t in sorted(header.items(),key=lambda x:x[1]["data_offsets"][0]):
            first,last = t["data_offsets"]
            assert first == end and t["dtype"] == "F32" and last-first == 4*prod(t["shape"]),key
            end = last
        assert end+(32760 if multi else 29032) == size
        def verify(k,shape):
            assert header[k]["shape"] == shape,k
        verify("cond_enc.spkr_enc.weight",[1024,256])
        verify("speech_head.weight",[8194 if multi else 6563,1024])
        verify("text_emb.weight",[2454 if multi else 50276,1024])
        if multi:
            verify("cond_enc.perceiver.pre_attention_query",[1,32,1024])
            for i in range(30):
                prefix = f"tfmr.layers.{i}."
                for p in "qkvo": verify(prefix+"self_attn."+p+"_proj.weight",[1024,1024])
                for p in ["gate","up"]: verify(prefix+"mlp."+p+"_proj.weight",[4096,1024])
                verify(prefix+"mlp.down_proj.weight",[1024,4096])
        else:
            for i in range(24):
                prefix = f"tfmr.h.{i}."
                for p,a,b in [("attn.c_attn",1024,3072),("attn.c_proj",1024,1024),("mlp.c_fc",1024,4096),("mlp.c_proj",4096,1024)]:
                    verify(prefix+p+".weight",[a,b])
                    verify(prefix+p+".bias",[b])
        print("PASS",stem,len(header),"F32 tensors, exact dimensions and offsets")

if __name__ == "__main__":
    import sys
    if len(sys.argv)>1: check_headers(Path(sys.argv[1]))
    subprocess.run(["docker","run","--rm","--network","none","-i","swift:6.2.1","swift","-swift-version","5","-"],input=code.encode(),check=True,timeout=90)
