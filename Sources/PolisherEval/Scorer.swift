import Foundation
import PolisherCore

struct CaseResult: Codable {
    var id: String
    var category: String
    var editsProposed: Int
    var editsApplied: Int
    var parseSucceeded: Bool
    var exactMatch: Bool
    var improved: Bool          // applied text is closer to expected than original was
    var falseEdit: Bool         // clean/protected case that got edited
    var latencyMs: Double
    var droppedAnchors: [String]
    var errorMessage: String?
}

struct EvalReport: Codable {
    var engine: String
    var corpusCases: Int
    var generatedAt: String
    var exactMatchRateErrors: Double      // errors+markdown+long: applied == expected
    var improvementRateErrors: Double     // applied closer to expected than original
    var falseEditRateClean: Double        // clean+protected edited at all (lower is better)
    var parseSuccessRate: Double
    var anchorDropRate: Double            // proposed anchors that didn't anchor / total proposed
    var latencyP50Ms: Double
    var latencyP95Ms: Double
    var byCategory: [String: CategoryStats]
    var cases: [CaseResult]
}

struct CategoryStats: Codable {
    var cases: Int
    var exactMatches: Int
    var improved: Int
    var falseEdits: Int
}

func percentile(_ sorted: [Double], _ p: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let idx = min(sorted.count - 1, Int((p * Double(sorted.count)).rounded(.down)))
    return sorted[idx]
}

func score(corpus: Corpus, engineName: String, outputs: [EngineOutput]) -> EvalReport {
    var results: [CaseResult] = []
    var byCategory: [String: CategoryStats] = [:]
    var latencies: [Double] = []
    var totalProposed = 0
    var totalDropped = 0

    for (evalCase, output) in zip(corpus.cases, outputs) {
        let (spans, dropped) = anchorEdits(output.anchoredEdits, in: evalCase.text)
        totalProposed += output.anchoredEdits.count
        totalDropped += dropped.count
        let applied = applyEdits(spans, to: evalCase.text) ?? evalCase.text

        let isCleanCategory = evalCase.category == "clean" || evalCase.category == "protected"
        let exact = applied == evalCase.expectedText
        let dBefore = levenshtein(evalCase.text, evalCase.expectedText)
        let dAfter = levenshtein(applied, evalCase.expectedText)
        let improved = dAfter < dBefore
        let falseEdit = isCleanCategory && !spans.isEmpty

        results.append(CaseResult(
            id: evalCase.id, category: evalCase.category,
            editsProposed: output.anchoredEdits.count, editsApplied: spans.count,
            parseSucceeded: output.parseSucceeded,
            exactMatch: exact, improved: improved || exact, falseEdit: falseEdit,
            latencyMs: output.latencyMs, droppedAnchors: dropped,
            errorMessage: output.errorMessage
        ))
        latencies.append(output.latencyMs)

        var stats = byCategory[evalCase.category] ?? CategoryStats(cases: 0, exactMatches: 0, improved: 0, falseEdits: 0)
        stats.cases += 1
        if exact { stats.exactMatches += 1 }
        if improved || exact { stats.improved += 1 }
        if falseEdit { stats.falseEdits += 1 }
        byCategory[evalCase.category] = stats
    }

    let errorCases = results.filter { $0.category == "errors" || $0.category == "markdown" || $0.category == "long" }
    let cleanCases = results.filter { $0.category == "clean" || $0.category == "protected" }
    let sortedLat = latencies.sorted()

    return EvalReport(
        engine: engineName,
        corpusCases: corpus.cases.count,
        generatedAt: ISO8601DateFormatter().string(from: Date()),
        exactMatchRateErrors: errorCases.isEmpty ? 0 : Double(errorCases.filter(\.exactMatch).count) / Double(errorCases.count),
        improvementRateErrors: errorCases.isEmpty ? 0 : Double(errorCases.filter(\.improved).count) / Double(errorCases.count),
        falseEditRateClean: cleanCases.isEmpty ? 0 : Double(cleanCases.filter(\.falseEdit).count) / Double(cleanCases.count),
        parseSuccessRate: results.isEmpty ? 0 : Double(results.filter(\.parseSucceeded).count) / Double(results.count),
        anchorDropRate: totalProposed == 0 ? 0 : Double(totalDropped) / Double(totalProposed),
        latencyP50Ms: percentile(sortedLat, 0.50),
        latencyP95Ms: percentile(sortedLat, 0.95),
        byCategory: byCategory,
        cases: results
    )
}

func printSummary(_ report: EvalReport) {
    func pct(_ x: Double) -> String { String(format: "%.1f%%", x * 100) }
    print("Engine: \(report.engine)  (\(report.corpusCases) cases)")
    print("  exact-match (errors/markdown/long): \(pct(report.exactMatchRateErrors))")
    print("  improved-toward-expected:           \(pct(report.improvementRateErrors))")
    print("  FALSE-EDIT rate (clean/protected):  \(pct(report.falseEditRateClean))   <- gate: <= 2%")
    print("  parse success:                      \(pct(report.parseSuccessRate))   <- gate: >= 99%")
    print("  anchor drop rate:                   \(pct(report.anchorDropRate))")
    print(String(format: "  latency p50/p95:                    %.0f ms / %.0f ms   <- gate p95: < 1500 ms", report.latencyP50Ms, report.latencyP95Ms))
    for category in report.byCategory.keys.sorted() {
        let s = report.byCategory[category]!
        print("  [\(category)] cases=\(s.cases) exact=\(s.exactMatches) improved=\(s.improved) falseEdits=\(s.falseEdits)")
    }
}
