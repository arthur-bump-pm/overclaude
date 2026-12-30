import XCTest
@testable import OverclaudeCore

final class CodexModelsTests: XCTestCase {
    private func ins() throws -> Insights {
        try Insights.decode(Data(#"""
        {"days":7,"claudeActivity":[{"account":"work","mac":"laptop","session":"c1","folder":"~/p","title":"","h":3600,"usd":5,"tokens":10,"models":{"opus":5}}],
         "codexActivity":[
          {"account":"primary","mac":"laptop","session":"x1","folder":"~/p","h":3600,"tokens":1100,"usd":200,
           "models":{"gpt-6.3-astra":{"tokens":1000,"input":900,"cached":600,"output":100,"usd":199.5},"gpt-6-luna":{"tokens":60,"input":50,"cached":0,"output":10,"usd":0.5},
                     "codex-auto-review":{"tokens":40,"input":40,"cached":0,"output":0}}},
          {"account":"team","mac":"hub","session":"x2","folder":"~/p","h":7200,"tokens":500,"usd":100,
           "models":{"gpt-6.3-astra":{"tokens":500,"input":400,"cached":0,"output":100,"usd":100}}},
          {"account":"primary","mac":"old","session":"x3","folder":"~/p","h":7200,"tokens":7,"usd":2}]}
        """#.utf8))
    }

    func testEveryModelWithItsExactUse() throws {
        let m = CodexModels(try ins())
        XCTAssertEqual(m.rows.map(\.model), ["gpt-6.3-astra", "gpt-6-luna", "codex-auto-review"])
        XCTAssertEqual(m.rows[0].use, CodexUse(tokens: 1500, input: 1300, cached: 600, output: 200, usd: 299.5))
        XCTAssertEqual(m.rows[0].sessions.count, 2)
        XCTAssertEqual(m.unpriced.map(\.model), ["codex-auto-review"])
        XCTAssertEqual(m.unsplit, 7)
        XCTAssertEqual(m.tokens, 1607)
        XCTAssertEqual(m.usd, 302, accuracy: 0.001, "value without a split still counts")
        var f = HistoryFilter(); f.macs = ["hub"]
        XCTAssertEqual(CodexModels(try ins(), filter: f).tokens, 500)
    }

    func testChartsNameTheModelAndFoldTheTinyOnes() throws {
        let t = UsageTimeline(try ins(), metric: .cost, hourly: true, now: Date(timeIntervalSince1970: 9000))
        XCTAssertEqual(t.keys, ["opus", "gpt-6.3-astra", "codex"])
        XCTAssertEqual(t.total, 307, accuracy: 0.001, "folding loses nothing")
        XCTAssertEqual(CodexModels.name("codex", among: t.keys), "Other Codex")
        XCTAssertEqual(CodexModels.name("codex"), "Codex")
        XCTAssertEqual(CodexModels.name("gpt-6.3-astra"), "GPT-6.3 Astra")
        XCTAssertEqual(CodexModels.name("opus"), "Opus")
        XCTAssertEqual(ActivitySummary(try ins()).days.first?.models["gpt-6.3-astra"], 299.5)
    }
}
