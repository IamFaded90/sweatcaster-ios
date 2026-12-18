import Foundation

#if LAB_DEVICE_CHECKS
// check_device_logic.py keeps this extension in the same file as GGUFHub so
// Swift can call its actual private decoder and filter on an offline fixture.
extension GGUFHub {
    static func checkCatalog() throws {
        let revision = String(repeating: "a", count: 40)
        let hash = String(repeating: "f", count: 64)
        func detail(pipeline: String = "text-generation", sha: String, id: String = "lab/model") throws -> Detail {
            func file(_ path: String, _ size: Int64 = 512, _ digest: String? = nil) -> [String: Any] {
                ["rfilename": path, "size": size, "lfs": ["sha256": digest ?? hash]]
            }
            let rows = [
                file("model-Q3.gguf"), file("../parent.gguf"), file("mmproj.gguf"),
                file("big.gguf", GGUFPhoneModel.maximumBytes + 1), file("tiny.gguf", 23),
                file("bad-hash.gguf", 1024, String(repeating: "g", count: 64)),
                file("model-Q4_K_M.gguf", 1024)
            ]
            let body: [String: Any] = ["id": id, "sha": sha, "pipeline_tag": pipeline,
                                       "gated": "manual", "siblings": rows]
            let bytes = try JSONSerialization.data(withJSONObject: body)
            let model = try JSONDecoder().decode(ModelInfo.self, from: bytes)
            return try modelDetail(model, repository: "lab/model")
        }
        let result = try detail(sha: revision)
        precondition(result.repository.requiresAccess)
        precondition(result.files.map(\.name) == ["model-Q4_K_M.gguf", "model-Q3.gguf"])
        precondition(result.files.allSatisfy { $0.revision == revision && $0.sha256 == hash })
        let imageModel = try detail(pipeline: "text-to-image", sha: revision)
        precondition(imageModel.files.isEmpty)
        precondition((try? detail(sha: "main")) == nil)
        precondition((try? detail(sha: revision, id: "other/one")) == nil)
    }
}
#endif

@main struct LabDownloadChecks {
    @MainActor static func main() throws {
        #if LAB_DEVICE_CHECKS
        try GGUFHub.checkCatalog()
        #endif
        for file in [LabDownloads.xxs, GGUFHub.qwenHauhau] {
            let fromURL = try GGUFHub.modelCardRepository("https://huggingface.co/" + file.repository)
            precondition(fromURL == file.repository)
            precondition(GGUFPhoneModel.validFileName(file.name))
            precondition(file.bytes > 1_000_000_000 && file.bytes < GGUFPhoneModel.maximumBytes)
            precondition(file.sha256.count == 64 && file.revision.count == 40)
        }
        for name in ["x.gguf/..", "../evil.gguf", ".hidden.gguf", "model-00001-of-00002.gguf", "mmproj-test.gguf"] {
            precondition(!GGUFPhoneModel.validFileName(name))
        }
        for name in ["http://huggingface.co/one/two", "https://huggingface.co.invalid/foo/model",
                     "https://fake@huggingface.co/one/two", "../evil", "api/models", "one/two/file"] {
            precondition((try? GGUFHub.modelCardRepository(name)) == nil)
        }
        precondition(GGUFHub.permittedHost(URL(string: "https://us.aws.cdn.hf.co/file")))
        precondition(!GGUFHub.permittedHost(URL(string: "https://nothf.co/file")))
        for value in ["https://huggingface.co.other.invalid", "http://cdn.hf.co/file",
                      "https://user@huggingface.co/file", "https://cdn.hf.co:9443/file"] {
            precondition(!GGUFHub.permittedHost(URL(string: value)))
        }
        precondition(ModelTransferPolicy.progress(written: 30, expected: 60) == 0.5)
        precondition(ModelTransferPolicy.progress(written: 70, expected: 60) == nil)
        precondition(ModelTransferPolicy.progress(written: -1, expected: 60) == nil)
        precondition(ModelTransferPolicy.progress(written: 0, expected: 0) == nil)
        precondition(!ModelTransferPolicy.keepResumeData(bytes: 0, status: 206))
        precondition(!ModelTransferPolicy.keepResumeData(bytes: 4_000_000, status: 206))
        precondition(ModelTransferPolicy.keepResumeData(bytes: 500, status: 206))
        for status in [401,403,416] {
            precondition(!ModelTransferPolicy.keepResumeData(bytes: 500, status: status))
        }
        let id = UUID()
        let current = ModelTransferPolicy.taskDescription(downloadID: id, attemptID: UUID())
        precondition(current != ModelTransferPolicy.taskDescription(downloadID: id, attemptID: UUID()))
        let read = try LabPDF.text(pageCount: 2) { ["Hej", "  Æble  "][$0] }
        precondition(read == "[Side 1]\nHej\n\n[Side 2]\nÆble")
        precondition((try? LabPDF.text(pageCount: 0) { _ in "x" }) == nil)
        precondition((try? LabPDF.text(pageCount: 129) { _ in "x" }) == nil)
        precondition((try? LabPDF.text(pageCount: 2) { $0 == 0 ? "ok" : nil }) == nil)
        precondition((try? LabPDF.text(pageCount: 2) { $0 == 0 ? "ok" : " " }) == nil)
        precondition((try? LabPDF.text(pageCount: 2) { _ in String(repeating: "ø", count: 8000) }) == nil)
        precondition(CloudModelKey.isValid("hf_abcdef"))
        precondition(!CloudModelKey.isValid("hf_"))
        precondition(!CloudModelKey.isValid("hf_foo\nbar"))
        print("PASS model catalog, path/host validation, transfer identity, resume policy, key validation, bounded PDF")
    }
}
