import Foundation
import Accelerate
import CryptoKit

// T3 only. Reuse the pinned Swift tokenizer, sampler, prompt resampler,
// Core ML S3Gen and Perth watermark. CPU reference path for Danish trials.
public enum RoestWeight: String, CaseIterable, Sendable {
    case small = "Røst 350M", large = "Røst 500M"
    public var bytes: Int { self == .small ? 1915480052 : 2143989752 }
    public var file: URL { URL.applicationSupportDirectory.appendingPathComponent(self == .small ? "roest350.safetensors" : "roest500.safetensors") }
    public var present: Bool { (try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize) == bytes }
    var digest: String { self == .small ? "5ddcdb7604390a0771de03b402f13a8f1895af332a8460b7dd91ff5951209c90" : "8ba307c4590b8e046369f225aae79fbc22633427a37e6e90f887d764447fc2f6" }
    public func install() async throws {
        let path = self == .small ? "350m/resolve/2a12d9c0be51fbebd6ae100ab5578caef8b6bd4f/t3_turbo_v1.safetensors" : "500m/resolve/7ce205cea6b3b36d9f60f18abb88ff21fa04ea0d/t3_mtl23ls_v2.safetensors"
        guard let url = URL(string:"https://huggingface.co/CoRal-project/roest-v3-chatterbox-" + path) else { throw URLError(.badURL) }
        let (temp,response) = try await URLSession.shared.download(from:url)
        defer { try? FileManager.default.removeItem(at:temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try verify(temp)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        if FileManager.default.fileExists(atPath:file.path) {
            _ = try FileManager.default.replaceItemAt(file,withItemAt:temp)
        } else { try FileManager.default.moveItem(at:temp,to:file) }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var destination = file
        try destination.setResourceValues(values)
    }
    func verify(_ url:URL) throws {
        guard try url.resourceValues(forKeys:[.fileSizeKey]).fileSize == bytes else { throw URLError(.cannotDecodeContentData) }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        var sha = SHA256()
        while let block = try handle.read(upToCount:4194304), !block.isEmpty {
            try Task.checkCancellation()
            sha.update(data:block)
        }
        guard sha.finalize().map({String(format:"%02x",$0)}).joined() == digest else { throw URLError(.cannotDecodeContentData) }
    }
}

private struct DanishWeights: Sendable {
    let data: Data
    let offsets: [String:Range<Int>]
    init(_ url:URL, multi:Bool) throws {
        try (multi ? RoestWeight.large : .small).verify(url)
        let mapped = try Data(contentsOf:url,options:.alwaysMapped)
        let start = 8 + Int(mapped.withUnsafeBytes { $0.loadUnaligned(as:UInt64.self) })
        struct Tensor: Decodable { let dtype:String; let data_offsets:[Int] }
        let header = try JSONDecoder().decode([String:Tensor].self,from:mapped.subdata(in:8..<start))
        var ranges = [String:Range<Int>]()
        for (name,t) in header {
            let a = t.data_offsets
            guard t.dtype == "F32", a.count == 2, a[0]>=0, a[1]>=a[0], start+a[1]<=mapped.count else { throw URLError(.cannotDecodeContentData) }
            ranges[name] = (start+a[0])..<(start+a[1])
        }
        data = mapped
        offsets = ranges
    }
    func row(_ key:String, _ index:Int = 0, _ width:Int = 1024) throws -> [Float] {
        guard let range = offsets[key], index >= 0, (index+1)*width*4 <= range.count else { throw ChatterboxError.shapeMismatch(key) }
        return data.withUnsafeBytes { raw in
            let ptr = raw.baseAddress!.advanced(by:range.lowerBound + index*width*4).assumingMemoryBound(to:Float.self)
            return Array(UnsafeBufferPointer(start:ptr,count:width))
        }
    }
    func project(_ x:[Float], _ key:String, _ count:Int, transpose:Bool = false, bias:Bool = false) throws -> [Float] {
        guard let r = offsets[key+".weight"], r.count == x.count*count*4 else { throw ChatterboxError.shapeMismatch(key) }
        var y = bias ? try row(key+".bias",0,count) : Array(repeating:Float.zero,count:count)
        data.withUnsafeBytes { raw in
            let w = raw.baseAddress!.advanced(by:r.lowerBound).assumingMemoryBound(to:Float.self)
            cblas_sgemv(CblasRowMajor,transpose ? CblasTrans : CblasNoTrans,
                Int32(transpose ? x.count : count), Int32(transpose ? count : x.count),1,w,
                Int32(transpose ? count : x.count),x,1,1,&y,1)
        }
        return y
    }
    func norm(_ x:[Float], _ key:String, rms:Bool) throws -> [Float] {
        let avg:Float = rms ? 0 : x.reduce(0,+)/1024
        let variance = x.reduce(Float.zero) { $0 + ($1-avg)*($1-avg) }/1024
        let scale = 1/sqrt(variance+0.00001)
        let w = try row(key+".weight")
        let b = rms ? [] : try row(key+".bias")
        return x.indices.map { (x[$0]-avg)*scale*w[$0] + (rms ? 0 : b[$0]) }
    }
}

private struct DanishAttention {
    var keys = [Float]()
    var values = [Float]()
    static func rotate(_ vector:inout [Float], at position:Int) {
        for j in 0..<32 {
            let angle = Float(position) / pow(Float(500000),Float(j)/32)
            let c = cos(angle), s = sin(angle)
            for i in stride(from:j,to:1024,by:64) {
                let x = vector[i], y = vector[i+32]
                vector[i] = x*c-y*s
                vector[i+32] = x*s+y*c
            }
        }
    }
    mutating func apply(_ query:[Float], _ k:[Float], _ v:[Float], rotary:Bool) -> [Float] {
        var q = query, key = k
        let n = keys.count/1024 + 1
        if rotary { Self.rotate(&q,at:n-1); Self.rotate(&key,at:n-1) }
        keys.append(contentsOf:key); values.append(contentsOf:v)
        var result = [Float](repeating:0,count:1024)
        var weights = [Float](repeating:0,count:n)
        for head in stride(from:0,to:1024,by:64) {
            keys.withUnsafeBufferPointer { kp in
                q.withUnsafeBufferPointer { qp in
                    cblas_sgemv(CblasRowMajor,CblasNoTrans,Int32(n),64,0.125,kp.baseAddress!+head,1024,qp.baseAddress!+head,1,0,&weights,1)
                }
            }
            let peak = weights.max() ?? 0
            var sum:Float = 0
            for i in weights.indices { weights[i] = exp(weights[i]-peak); sum += weights[i] }
            values.withUnsafeBufferPointer { vp in
                result.withUnsafeMutableBufferPointer { out in
                    cblas_sgemv(CblasRowMajor,CblasTrans,Int32(n),64,1/sum,vp.baseAddress!+head,1024,weights,1,0,out.baseAddress!+head,1)
                }
            }
        }
        return result
    }
}

private func addRows(_ a:[Float],_ b:[Float]) -> [Float] { zip(a,b).map(+) }

private struct DanishDecoder {
    let w:DanishWeights
    let multi:Bool
    var cache = (0..<30).map { _ in DanishAttention() }
    var position = 0
    mutating func step(_ input:[Float], logits:Bool) throws -> [Float] {
        var x = multi ? input : try addRows(input,w.row("tfmr.wpe.weight",position))
        position += 1
        for layer in 0..<(multi ? 30 : 24) {
            try Task.checkCancellation()
            let p = (multi ? "tfmr.layers." : "tfmr.h.") + String(layer) + "."
            let h = try w.norm(x,p+(multi ? "input_layernorm" : "ln_1"),rms:multi)
            let q,k,v:[Float]
            if multi {
                q = try w.project(h,p+"self_attn.q_proj",1024)
                k = try w.project(h,p+"self_attn.k_proj",1024)
                v = try w.project(h,p+"self_attn.v_proj",1024)
            } else {
                let all = try w.project(h,p+"attn.c_attn",3072,transpose:true,bias:true)
                q = Array(all[..<1024]); k = Array(all[1024..<2048]); v = Array(all[2048...])
            }
            let context = cache[layer].apply(q,k,v,rotary:multi)
            let attn = try w.project(context,p+(multi ? "self_attn.o_proj" : "attn.c_proj"),1024,transpose:!multi,bias:!multi)
            x = addRows(x,attn)
            let y = try w.norm(x,p+(multi ? "post_attention_layernorm" : "ln_2"),rms:multi)
            if multi {
                var a = try w.project(y,p+"mlp.gate_proj",4096)
                let b = try w.project(y,p+"mlp.up_proj",4096)
                for i in a.indices { a[i] = a[i] * b[i] / (1 + exp(-a[i])) }
                x = try addRows(x,w.project(a,p+"mlp.down_proj",1024))
            } else {
                var a = try w.project(y,p+"mlp.c_fc",4096,transpose:true,bias:true)
                for i in a.indices {
                    let t = a[i]
                    a[i] = 0.5*t*(1+tanh(0.79788456*(t+0.044715*t*t*t)))
                }
                x = try addRows(x,w.project(a,p+"mlp.c_proj",1024,transpose:true,bias:true))
            }
        }
        guard logits else { return [] }
        x = try w.norm(x,multi ? "tfmr.norm" : "tfmr.ln_f",rms:multi)
        return try w.project(x,"speech_head",multi ? 8194 : 6563,bias:!multi)
    }
}

struct RoestBackend: T3Backend {
    private let w:DanishWeights
    let multi:Bool
    let maxLen = 512
    let encode:@Sendable (String) -> [Int32]
    init(file:URL,directory:URL,multi:Bool) async throws {
        self.multi = multi
        w = try DanishWeights(file,multi:multi)
        if multi {
            let tokenizer = try await MTLTextTokenizer(modelFolder:directory)
            encode = { tokenizer.encode($0.replacingOccurrences(of:"₹",with:" indiske rupier "),language:"da") }
        } else {
            let tokenizer = try await TextTokenizer(modelFolder:directory)
            encode = { tokenizer.encode($0) }
        }
    }
    func chunk(_ text:String,conds:Conditionals,options:GenerationOptions) -> [[Int32]] {
        TextChunker(encode:encode).chunk(text,maxTokens:80)
    }
    func segments(_ text:String,conds:Conditionals,options:GenerationOptions) -> [TextChunker.Segment] {
        TextChunker(encode:encode).segments(text,maxTokens:80,sentencePause:options.sentencePause,commaPause:options.commaPause)
    }
    private func speech(_ token:Int,_ position:Int) throws -> [Float] {
        let row = try w.row("speech_emb.weight",token)
        return multi ? try addRows(row,w.row("speech_pos_emb.emb.weight",position)) : row
    }
    private func prefix(_ conds:Conditionals,_ options:GenerationOptions) throws -> [[Float]] {
        var prefix = [try w.project(conds.speakerEmb,"cond_enc.spkr_enc",1024,bias:true)]
        let prompt = try conds.condPromptSpeechTokens.enumerated().map { try speech(Int($0.element),$0.offset) }
        guard multi else { return prefix + prompt }
        guard !prompt.isEmpty else { throw ChatterboxError.invalidModelOutput("Missing reference") }
        func attn(_ name:String,_ size:Int = 1024) throws -> [Float] {
            try w.row("cond_enc.perceiver.attn."+name,0,size)
        }
        let p = try Perceiver(query:w.row("cond_enc.perceiver.pre_attention_query",0,32768),
            normW:attn("norm.weight"),normB:attn("norm.bias"),
            qW:attn("to_q.weight",1048576),qB:attn("to_q.bias"),
            kW:attn("to_k.weight",1048576),kB:attn("to_k.bias"),
            vW:attn("to_v.weight",1048576),vB:attn("to_v.bias"),
            outW:attn("proj_out.weight",1048576),outB:attn("proj_out.bias"))
        let context = p.forward(prompt.flatMap{$0},n:prompt.count)
        for i in stride(from:0,to:context.count,by:1024) { prefix.append(Array(context[i..<(i+1024)])) }
        prefix.append(try w.row("cond_enc.emotion_adv_fc.weight").map { $0 * options.exaggeration })
        return prefix
    }
    func generate(textTokens:[Int32],conds:Conditionals,options:GenerationOptions) throws -> T3Result {
        let start = Date()
        var decoder = DanishDecoder(w:w,multi:multi)
        for x in try prefix(conds,options) { _ = try decoder.step(x,logits:false) }
        var blank = multi && options.cfgWeight != 0 ? decoder : nil
        for (i,t) in textTokens.enumerated() {
            var vector = try w.row("text_emb.weight",Int(t))
            if multi { vector = try addRows(vector,w.row("text_pos_emb.emb.weight",i)) }
            _ = try decoder.step(vector,logits:false)
            if blank != nil { _ = try blank?.step([Float](repeating:0,count:1024),logits:false) }
        }
        let n = decoder.position + 1
        let decode = Date()
        var sampler = Sampler(options:options)
        var output = [Int]()
        for i in 0..<max(0,min(options.maxTokens,Constants.maxVocoderTokens-conds.promptTokens.count)) {
            let x = try speech(output.last ?? 6561,i)
            var scores = try decoder.step(x,logits:true)
            if let other = try blank?.step(x,logits:true) {
                for j in scores.indices { scores[j] += options.cfgWeight*(scores[j]-other[j]) }
            }
            guard scores.allSatisfy({ $0.isFinite }) else { throw ChatterboxError.invalidModelOutput("Røst logits") }
            let next = sampler.sample(logits:Array(scores.prefix(6563)),previous:output,minTokensReached:i>=options.minTokens)
            if next == 6562 { break }
            guard next < 6561 else { throw ChatterboxError.invalidModelOutput("Unexpected start token") }
            output.append(next)
        }
        guard !output.isEmpty else { throw ChatterboxError.invalidModelOutput("Røst audio") }
        return T3Result(tokens:output,prefillLength:n,prefillTime:decode.timeIntervalSince(start),decodeTime:Date().timeIntervalSince(decode))
    }
}
