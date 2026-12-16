import XCTest
@testable import Yorozu

final class SearchScorerTests: XCTestCase {
    func testArithmeticEvaluatorSupportsFourOperationsAndPrecedence() {
        XCTAssertEqual(ArithmeticExpressionEvaluator.evaluate("1 + 1"), "2")
        XCTAssertEqual(ArithmeticExpressionEvaluator.evaluate("2 + 3 * 4"), "14")
        XCTAssertEqual(ArithmeticExpressionEvaluator.evaluate("(10 - 4) / 3"), "2")
        XCTAssertEqual(ArithmeticExpressionEvaluator.evaluate("17 % 5"), "2")
    }

    func testArithmeticEvaluatorRejectsUnsafeOrIncompleteExpressions() {
        XCTAssertNil(ArithmeticExpressionEvaluator.evaluate("Visual Studio Code"))
        XCTAssertNil(ArithmeticExpressionEvaluator.evaluate("1 / 0"))
        XCTAssertNil(ArithmeticExpressionEvaluator.evaluate("1 +"))
        XCTAssertNil(ArithmeticExpressionEvaluator.evaluate("1 + unknown"))
        XCTAssertNil(ArithmeticExpressionEvaluator.evaluate("1足す1"))
        XCTAssertNil(ArithmeticExpressionEvaluator.evaluate("1 × 1"))
        XCTAssertNil(ArithmeticExpressionEvaluator.evaluate("1 ÷ 1"))
        XCTAssertNil(ArithmeticExpressionEvaluator.evaluate("１＋１"))
    }

    func testArithmeticEvaluatorReportsDivisionByZeroSeparately() {
        XCTAssertEqual(
            ArithmeticExpressionEvaluator.evaluateDetailed("1 / 0"),
            .divisionByZero
        )
        XCTAssertEqual(
            ArithmeticExpressionEvaluator.evaluateDetailed("10 % 0"),
            .divisionByZero
        )
        XCTAssertNil(ArithmeticExpressionEvaluator.evaluateDetailed("1 / 0 + invalid"))
    }

    func testNormalizationHandlesWidthCaseDiacriticsAndWhitespace() {
        XCTAssertEqual("  ＣＡＦÉ   App  ".launcherNormalized, "cafe app")
        XCTAssertEqual("ば".launcherNormalized, "は\u{3099}".launcherNormalized)
    }

    func testExactPrefixTokenAcronymSubstringAndFuzzyMatches() {
        let visualStudioCode = application(name: "Visual Studio Code")
        let code = application(name: "Code")
        let codeRunner = application(name: "Code Runner")
        let applications = [visualStudioCode, codeRunner, code]

        XCTAssertEqual(
            SearchScorer.rank(applications: applications, query: "code").first?.id,
            code.id
        )
        XCTAssertEqual(
            SearchScorer.rank(applications: [codeRunner], query: "code r").first?.id,
            codeRunner.id
        )
        XCTAssertEqual(
            SearchScorer.rank(applications: [visualStudioCode], query: "vis cod").first?.id,
            visualStudioCode.id
        )
        XCTAssertEqual(
            SearchScorer.rank(applications: [visualStudioCode], query: "vsc").first?.id,
            visualStudioCode.id
        )
        XCTAssertEqual(
            SearchScorer.rank(applications: [visualStudioCode], query: "studio").first?.id,
            visualStudioCode.id
        )
        XCTAssertEqual(
            SearchScorer.rank(applications: [visualStudioCode], query: "vsl").first?.id,
            visualStudioCode.id
        )
    }

    func testExactMatchBeatsFrequentlyUsedSubstring() {
        let exact = application(name: "Code")
        let frequent = application(
            name: "Visual Studio Code",
            preference: LauncherPreference(
                alias: nil,
                isPinned: true,
                pinnedAt: Date(),
                launchCount: 10_000,
                lastLaunchedAt: Date()
            )
        )

        let results = SearchScorer.rank(
            applications: [frequent, exact],
            query: "code"
        )

        XCTAssertEqual(results.first?.primaryName, "Code")
    }

    func testAliasParticipatesInSearch() {
        let application = application(
            name: "Visual Studio Code",
            preference: LauncherPreference(
                alias: "editor",
                isPinned: false,
                pinnedAt: nil,
                launchCount: 0,
                lastLaunchedAt: nil
            )
        )

        XCTAssertEqual(
            SearchScorer.rank(applications: [application], query: "editor").first?.id,
            application.id
        )
    }

    func testEmptyQueryOrdersPinnedThenRecentThenUnused() {
        let now = Date()
        let pinned = application(
            name: "Pinned",
            preference: LauncherPreference(
                alias: nil,
                isPinned: true,
                pinnedAt: now.addingTimeInterval(-10),
                launchCount: 1,
                lastLaunchedAt: now.addingTimeInterval(-1_000)
            )
        )
        let recent = application(
            name: "Recent",
            preference: LauncherPreference(
                alias: nil,
                isPinned: false,
                pinnedAt: nil,
                launchCount: 1,
                lastLaunchedAt: now
            )
        )
        let unused = application(name: "Unused")

        let results = SearchScorer.rank(
            applications: [unused, recent, pinned],
            query: "",
            now: now
        )

        XCTAssertEqual(results.map(\.primaryName), ["Pinned", "Recent", "Unused"])
    }

    func testBoundedSearchMatchesFullRankingIncludingTiesAndLateMatches() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let applications = (0..<80).map { index in
            var preference = LauncherPreference.empty
            // Same name and score, distinguishable by alias even at the cutoff.
            preference.alias = index == 79 ? "app" : "shortcut \(index)"
            preference.isPinned = index == 78
            preference.lastLaunchedAt = index == 77 ? now : nil
            return application(name: "App \(index % 5)", preference: preference)
        }

        for query in ["", "app", "App 3", "shortcut", "no match"] {
            let full = SearchScorer.rank(
                applications: applications, query: query, now: now, limit: applications.count
            )
            for limit in [0, 1, 20] {
                let bounded = SearchScorer.rank(
                    applications: applications, query: query, now: now, limit: limit
                )
                XCTAssertEqual(bounded, Array(full.prefix(limit)), "query: \(query), limit: \(limit)")
            }
        }
    }

    func testBundleMatchCanStillBeatAWeakerNameMatch() {
        let app = application(name: "Editor")
        XCTAssertEqual(SearchScorer.totalScore(for: app, query: "editor"), 1_000)
        XCTAssertEqual(SearchScorer.totalScore(for: app, query: "test.editor"), 900)
        XCTAssertEqual(SearchScorer.totalScore(for: app, query: "test"), 800)
    }

    func testSearchP95StaysUnderThirtyMillisecondsWithTwoThousandApplications() {
        let applications = (0..<2_000).map { application(name: "Application \($0)") }
        for _ in 0..<10 {
            _ = SearchScorer.rank(applications: applications, query: "app199")
        }

        var durations: [TimeInterval] = []
        durations.reserveCapacity(100)
        for _ in 0..<100 {
            let start = ProcessInfo.processInfo.systemUptime
            _ = SearchScorer.rank(applications: applications, query: "app199")
            durations.append(ProcessInfo.processInfo.systemUptime - start)
        }

        let sorted = durations.sorted()
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        XCTAssertLessThan(p95, 0.030, "p95 was \(p95 * 1_000)ms")
    }

    private func application(
        name: String,
        preference: LauncherPreference = .empty
    ) -> LaunchableApplication {
        LaunchableApplication(
            id: ApplicationIdentity(rawValue: "bundle:test.\(name.launcherNormalized)"),
            bundleIdentifier: "test.\(name.launcherNormalized)",
            canonicalURL: URL(fileURLWithPath: "/Applications/\(name).app"),
            displayName: name,
            localizedName: nil,
            version: "1.0",
            preference: preference
        )
    }
}
