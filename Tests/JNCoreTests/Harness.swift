import Foundation

public struct TestFailure: Error {
    public let message: String
}

public enum TestRecorder {
    private static let lock = NSLock()
    private static var storedFailures: [String] = []
    private static var currentName: String = ""

    public static func begin(_ name: String) {
        lock.lock()
        currentName = name
        storedFailures = []
        lock.unlock()
    }

    public static func record(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let entry = "\(file):\(line): \(message)"
        lock.lock()
        storedFailures.append(entry)
        lock.unlock()
    }

    public static func end() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let result = storedFailures
        storedFailures = []
        return result
    }
}

open class XCTestCase {
    public required init() {}
    open func setUp() async throws {}
    open func tearDown() async throws {}
}

public func XCTAssertTrue(_ expression: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do {
        if try !expression() {
            TestRecorder.record("XCTAssertTrue failed" + suffix(message()), file: file, line: line)
        }
    } catch {
        TestRecorder.record("XCTAssertTrue threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertFalse(_ expression: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do {
        if try expression() {
            TestRecorder.record("XCTAssertFalse failed" + suffix(message()), file: file, line: line)
        }
    } catch {
        TestRecorder.record("XCTAssertFalse threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertNotEqual<T: Equatable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do {
        let left = try lhs()
        let right = try rhs()
        if left == right {
            TestRecorder.record("XCTAssertNotEqual failed: \(left) == \(right)" + suffix(message()), file: file, line: line)
        }
    } catch {
        TestRecorder.record("XCTAssertNotEqual threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertEqual<T: Equatable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do {
        let left = try lhs()
        let right = try rhs()
        if left != right {
            TestRecorder.record("XCTAssertEqual failed: \(left) != \(right)" + suffix(message()), file: file, line: line)
        }
    } catch {
        TestRecorder.record("XCTAssertEqual threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertEqual(_ lhs: @autoclosure () throws -> Double, _ rhs: @autoclosure () throws -> Double, accuracy: Double, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do {
        let left = try lhs()
        let right = try rhs()
        if abs(left - right) > accuracy {
            TestRecorder.record("XCTAssertEqual failed: \(left) is not within \(accuracy) of \(right)" + suffix(message()), file: file, line: line)
        }
    } catch {
        TestRecorder.record("XCTAssertEqual threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertNil<T>(_ expression: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do {
        if let value = try expression() {
            TestRecorder.record("XCTAssertNil failed: got \(value)" + suffix(message()), file: file, line: line)
        }
    } catch {
        TestRecorder.record("XCTAssertNil threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertNotNil<T>(_ expression: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do {
        if try expression() == nil {
            TestRecorder.record("XCTAssertNotNil failed" + suffix(message()), file: file, line: line)
        }
    } catch {
        TestRecorder.record("XCTAssertNotNil threw error: \(error)", file: file, line: line)
    }
}

public func XCTUnwrap<T>(_ expression: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) throws -> T {
    if let value = try expression() { return value }
    let text = "XCTUnwrap failed: value was nil" + suffix(message())
    TestRecorder.record(text, file: file, line: line)
    throw TestFailure(message: text)
}

private func suffix(_ message: String) -> String {
    message.isEmpty ? "" : " - \(message)"
}

public struct TestCaseEntry {
    public let name: String
    public let run: () async throws -> Void

    public init(name: String, run: @escaping () async throws -> Void) {
        self.name = name
        self.run = run
    }
}

public enum JNTestRunner {
    public static func allTests() -> [TestCaseEntry] {
        var entries: [TestCaseEntry] = []
        entries.append(TestCaseEntry(name: "SmokeTests.testVersion") { try SmokeTests().testVersion() })
        entries.append(TestCaseEntry(name: "CoreTests.testSemverAndModelPatterns") { CoreTests().testSemverAndModelPatterns() })
        entries.append(TestCaseEntry(name: "CoreTests.testCompactNumberFormatting") { CoreTests().testCompactNumberFormatting() })
        entries.append(TestCaseEntry(name: "CoreTests.testAccessTokens") { CoreTests().testAccessTokens() })
        entries.append(TestCaseEntry(name: "CoreTests.testPrivacyRedactionRestoreAndWhitelist") { CoreTests().testPrivacyRedactionRestoreAndWhitelist() })
        entries.append(TestCaseEntry(name: "CoreTests.testPrivacyJSONModesAndCustomRules") { CoreTests().testPrivacyJSONModesAndCustomRules() })
        entries.append(TestCaseEntry(name: "CoreTests.testStreamRestorerAcrossChunks") { CoreTests().testStreamRestorerAcrossChunks() })
        entries.append(TestCaseEntry(name: "CoreTests.testStreamRestorerDoesNotSplitPlaceholderAtCut") { CoreTests().testStreamRestorerDoesNotSplitPlaceholderAtCut() })
        entries.append(TestCaseEntry(name: "CoreTests.testConfigStoreRoundTripAndCorruptBackup") { try CoreTests().testConfigStoreRoundTripAndCorruptBackup() })
        entries.append(TestCaseEntry(name: "CoreTests.testDatabaseLogsStatsAndRetention") { try CoreTests().testDatabaseLogsStatsAndRetention() })
        entries.append(TestCaseEntry(name: "TranslatorTests.testCompatibilityMatrix") { TranslatorTests().testCompatibilityMatrix() })
        entries.append(TestCaseEntry(name: "TranslatorTests.testAnthropicClientToOpenAIChatUpstream") { try TranslatorTests().testAnthropicClientToOpenAIChatUpstream() })
        entries.append(TestCaseEntry(name: "TranslatorTests.testOpenAIChatClientToAnthropicUpstream") { try TranslatorTests().testOpenAIChatClientToAnthropicUpstream() })
        entries.append(TestCaseEntry(name: "TranslatorTests.testResponseParsingAndRenderingAcrossProtocols") { try TranslatorTests().testResponseParsingAndRenderingAcrossProtocols() })
        entries.append(TestCaseEntry(name: "TranslatorTests.testErrorEnvelopeFormats") { try TranslatorTests().testErrorEnvelopeFormats() })
        entries.append(TestCaseEntry(name: "TranslatorTests.testStreamParserAndRenderers") { try TranslatorTests().testStreamParserAndRenderers() })
        entries.append(TestCaseEntry(name: "GatewayEndToEndTests.testHealthAuthModelsAndPassthroughKeyReplacement") { try await GatewayEndToEndTests().testHealthAuthModelsAndPassthroughKeyReplacement() })
        entries.append(TestCaseEntry(name: "GatewayEndToEndTests.testRoutingFallbackAndFailureWhenFallbackDisabled") { try await GatewayEndToEndTests().testRoutingFallbackAndFailureWhenFallbackDisabled() })
        entries.append(TestCaseEntry(name: "GatewayEndToEndTests.testPrivacyRedactionRestoreNonStreamAndLogPreview") { try await GatewayEndToEndTests().testPrivacyRedactionRestoreNonStreamAndLogPreview() })
        entries.append(TestCaseEntry(name: "GatewayEndToEndTests.testPrivacyBlockModeUsesAnthropicErrorEnvelope") { try await GatewayEndToEndTests().testPrivacyBlockModeUsesAnthropicErrorEnvelope() })
        entries.append(TestCaseEntry(name: "GatewayEndToEndTests.testAnthropicClientToOpenAIChatTranslationEndToEnd") { try await GatewayEndToEndTests().testAnthropicClientToOpenAIChatTranslationEndToEnd() })
        entries.append(TestCaseEntry(name: "GatewayEndToEndTests.testStreamingPassthroughRestoresSplitPlaceholder") { try await GatewayEndToEndTests().testStreamingPassthroughRestoresSplitPlaceholder() })
        entries.append(TestCaseEntry(name: "GatewayEndToEndTests.testNoProviderAndMethodErrors") { try await GatewayEndToEndTests().testNoProviderAndMethodErrors() })
        return entries
    }

    public static func runAll() async -> Int {
        let entries = allTests()
        var totalFailures = 0
        var failedTests = 0
        let started = Date()
        print("JN-Router self test · \(entries.count) tests")
        print(String(repeating: "─", count: 64))
        for entry in entries {
            TestRecorder.begin(entry.name)
            let testStarted = Date()
            do {
                try await entry.run()
            } catch let failure as TestFailure {
                _ = failure
            } catch {
                TestRecorder.record("Threw error: \(error)")
            }
            let failures = TestRecorder.end()
            let ms = Int(Date().timeIntervalSince(testStarted) * 1000)
            if failures.isEmpty {
                print("✓ \(entry.name) (\(ms) ms)")
            } else {
                failedTests += 1
                totalFailures += failures.count
                print("✗ \(entry.name) (\(ms) ms)")
                for failure in failures { print("    \(failure)") }
            }
        }
        let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
        print(String(repeating: "─", count: 64))
        if totalFailures == 0 {
            print("All \(entries.count) tests passed in \(elapsed)s")
        } else {
            print("\(failedTests) of \(entries.count) tests failed with \(totalFailures) assertion failures (\(elapsed)s)")
        }
        return totalFailures
    }
}
