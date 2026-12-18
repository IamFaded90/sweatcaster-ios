import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Offline harness. Build only these standalone checks with -D LAB_CLOUD_CHECKS on Linux.
@main @MainActor struct LabCloudChecks {
    static var next = ""
    static var calls = [URLRequest]()
    static var fail: LabCloudFailure?
    static func main() async throws {
        let owner = UUID(), other = UUID(), task = UUID()
        defer { try? LabCloud.purge(owner:owner); try? LabCloud.purge(owner:other); LabCloud.mock = nil }
        let nvidia = "nvapi-" + String(repeating:"x",count:32)
        let router = "sk-or-v1-" + String(repeating:"y",count:32)
        let free = #"{"data":[{"id":"a/mini:free","pricing":{"prompt":"0","completion":"0.000"}},{"id":"a/qwen:free","pricing":{"prompt":"0","completion":"0","request":"0"}},{"id":"a/paid:free","pricing":{"prompt":"1e-500","completion":"0"}},{"id":"b/paid","pricing":{"prompt":"0","completion":"0"}},{"id":"c/missing:free","pricing":{"completion":"0"}},{"id":"c/request:free","pricing":{"prompt":"0","completion":"0","request":"0.1"}},{"id":"d/media:free","pricing":{"prompt":"0","completion":"0"},"architecture":{"output_modalities":["image"]}}]}"#
        let nv = #"{"data":[{"id":"nvidia/nemotron-3.5-bolt-e4b"},{"id":"z-ai/glm-5.3-flash"},{"id":"nvidia/nemotron-rerank-1b"}]}"#
        let answer = #"{"choices":[{"finish_reason":"stop","message":{"content":"<think>hidden</think> Hej"}}],"usage":{"prompt_tokens":12,"completion_tokens":9,"cost":0}}"#
        next = answer

        LabCloud.mock = { request in
            calls.append(request)
            guard let url = request.url, url.scheme == "https" else { fatalError() }
            let isRouter = url.host == "openrouter.ai"
            precondition(isRouter || url.host == "integrate.api.nvidia.com")
            precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer " + (isRouter ? router : nvidia))
            if let error = fail { fail = nil; throw error }
            switch url.lastPathComponent {
            case "key": precondition(isRouter); return Data(#"{"data":{}}"#.utf8)
            case "models": return Data((isRouter ? free : nv).utf8)
            case "completions":
                guard let data = request.httpBody, request.httpMethod == "POST" else { fatalError() }
                let body = try LabCloudAPI.object(data)
                precondition(body["max_tokens"] as? Int == 2048)
                precondition(!String(decoding:data,as:UTF8.self).contains(nvidia))
                if isRouter {
                    let route = body["provider"] as? [String:Any]
                    precondition(route?["max_price"] as? [String:Int] == ["prompt":0,"completion":0,"request":0])
                    precondition(route?["allow_fallbacks"] as? Bool == false)
                    precondition(route?["data_collection"] as? String == "deny")
                }
                return Data(next.utf8)
            default: fatalError()
            }
        }

        let local = try LabCloud.prepare(owner:owner,prompt:"Hej")
        precondition(local == nil)
        do { try LabCloud.importKey(owner:owner,provider:"nvidia",key:router); fatalError() }
        catch LabCloudFailure.key {}
        try LabCloud.importKey(owner:owner,provider:"nvidia",key:nvidia)
        precondition(calls.isEmpty && !LabCloud.hasKey(other,.nvidia) && LabCloud.label(owner:owner) == nil)
        try await LabCloud.refresh(owner:owner,provider:.nvidia)
        precondition(LabCloud.catalog(owner,.nvidia)?.models.count == 2)
        var config = LabCloudSettings()
        config.select(.nvidia)
        do { try LabCloud.configure(owner:owner,settings:config); fatalError() }
        catch LabCloudFailure.price {}
        config.freeOnly = false
        try LabCloud.configure(owner:owner,settings:config)
        let run = try LabCloud.prepare(owner:owner,prompt:"Hej")!
        precondition(run.label.contains("bolt"))
        let complex = try LabCloud.prepare(owner:owner,prompt:"Del et\nDel to")!
        precondition(complex.label.contains("glm"))
        let resumed = try LabCloud.prepare(owner:owner,prompt:"Hej",resuming:complex.modelID)!
        precondition(resumed.modelID == complex.modelID)
        do { _ = try LabCloud.prepare(owner:owner,prompt:"Hej",resuming:"local"); fatalError() }
        catch LabCloudFailure.changed {}
        do { _ = try await run.generate(taskID:task,prompt:"Hej",rules:"",structured:false); fatalError() }
        catch LabCloudFailure.denied {}
        run.approve(taskID:task)
        run.approve(taskID:other)
        do { _ = try await run.generate(taskID:other,prompt:"Hej",rules:"",structured:false); fatalError() }
        catch LabCloudFailure.denied {}
        do { _ = try await run.generate(taskID:task,prompt:"Hej",rules:nvidia,structured:false); fatalError() }
        catch LabCloudFailure.sensitive {}
        precondition(calls.count == 1)
        let text = try await run.generate(taskID:task,prompt:"Hej",rules:"",structured:false)
        precondition(text == "Hej" && LabCloud.usage(owner:owner).attempts == 1)
        try LabCloud.disconnect(owner:owner,provider:.nvidia)
        do { _ = try await run.generate(taskID:task,prompt:"Hej",rules:"",structured:false); fatalError() }
        catch LabCloudFailure.changed {}
        precondition(LabCloud.label(owner:owner) == nil && !LabCloud.hasKey(owner,.nvidia))
        precondition(LabCloudAPI.isZeroCost("0") && !LabCloudAPI.isZeroCost("0.001"))
        print("PASS NVIDIA isolation, key import, free-only guard, intent choice, pinned resume, consent, redaction, revocation")

        try await LabCloud.refresh(owner:other,provider:.openrouter,newKey:router)
        precondition(LabCloud.catalog(other,.openrouter)?.models == ["a/mini:free","a/qwen:free"])
        config.select(.openrouter)
        config.freeOnly = true
        config.dailyCalls = 3
        config.preferred = "a/mini:free"
        config.reserve = "a/qwen:free"
        try LabCloud.configure(owner:other,settings:config)
        let cloud = try LabCloud.prepare(owner:other,prompt:"Hej")!
        precondition(cloud.consentText.contains(config.reserve))
        cloud.approve(taskID:task)
        fail = .quota
        do { _ = try await cloud.generate(taskID:task,prompt:"Hej",rules:"",structured:true); fatalError() }
        catch LabCloudFailure.quota {}
        precondition(LabCloud.usage(owner:other).attempts == 1)
        fail = .unavailable
        _ = try await cloud.generate(taskID:task,prompt:"Hej",rules:"",structured:true)
        precondition(cloud.label.contains("qwen"))
        let usage = LabCloud.usage(owner:other)
        precondition(usage.attempts == 3 && usage.completed == 1 && usage.input == 12 && usage.output == 9)
        do { _ = try await cloud.generate(taskID:task,prompt:"Hej",rules:"",structured:true); fatalError() }
        catch LabCloudFailure.budget {}
        precondition(LabCloud.usage(owner:owner).attempts == 1)
        print("PASS OpenRouter pricing, provider restrictions, explicit reserve, quota stop, persistent call limit and token counters")

        config.dailyCalls = 6
        try LabCloud.configure(owner:other,settings:config)
        let newRun = try LabCloud.prepare(owner:other,prompt:"Hej")!
        newRun.approve(taskID:task)
        next = answer.replacingOccurrences(of:"stop",with:"length")
        do { _ = try await newRun.generate(taskID:task,prompt:"Hej",rules:"",structured:true); fatalError() }
        catch LabCloudFailure.truncated {}
        precondition(LabCloud.usage(owner:other).measured == 2 && LabCloud.usage(owner:other).completed == 1)
        next = answer.replacingOccurrences(of:"</think>",with:"")
        do { _ = try await newRun.generate(taskID:task,prompt:"Hej",rules:"",structured:true); fatalError() }
        catch LabCloudFailure.reply {}
        next = answer.replacingOccurrences(of:#""cost":0"#,with:#""cost":2"#)
        do { _ = try await newRun.generate(taskID:task,prompt:"Hej",rules:"",structured:true); fatalError() }
        catch LabCloudFailure.price {}
        precondition(LabCloud.label(owner:other) == nil)
        try LabCloud.eraseUsage(owner:other)
        precondition(LabCloud.usage(owner:other).attempts == 0 && LabCloud.hasKey(other,.openrouter))
        precondition(LabCloud.usage(owner:owner).attempts == 1)
        LabCloud.mock = { _ in
            try LabCloud.purge(owner:other)
            return Data(#"{"data":{}}"#.utf8)
        }
        do { try await LabCloud.refresh(owner:other,provider:.openrouter); fatalError() }
        catch LabCloudFailure.changed {}
        precondition(!LabCloud.hasKey(other,.openrouter) && LabCloud.usage(owner:other).attempts == 0)
        print("PASS truncated and malformed output, unexpected charges, deletion during refresh. No live HTTP or credentials.")
    }
}
