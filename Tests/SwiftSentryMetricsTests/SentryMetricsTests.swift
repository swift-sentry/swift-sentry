import Foundation
@testable import SwiftSentryMetrics
import Testing

@Suite
struct SentryMetricsTests {
    @Test
    func flush_shouldSendBufferedMetricsWithDefaultAttributes() async throws {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetrics.make(transport: transport)
        sut.record(SentryMetric(name: "a", value: .counter(1), attributes: ["sentry.release": .string("own")]))
        sut.record(SentryMetric(name: "b", value: .counter(1)))

        // Act
        await sut.flush()

        // Assert
        let batch = try #require(transport.batches.first)
        #expect(transport.batches.count == 1)
        #expect(batch.compactMap { $0["name"] as? String } == ["a", "b"])
        let attributes = try #require(batch.last?["attributes"] as? [String: [String: Any]])
        #expect(attributes["sentry.release"]?["value"] as? String == "abc123")
        #expect(attributes["sentry.environment"]?["value"] as? String == "Test")
        #expect(attributes["sentry.sdk.name"]?["value"] as? String == "swift-sentry-metrics")
        let ownAttributes = try #require(batch.first?["attributes"] as? [String: [String: Any]])
        #expect(ownAttributes["sentry.release"]?["value"] as? String == "own")
    }

    @Test
    func flush_withMoreThanBatchSize_shouldSendSeveralEnvelopes() async {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetrics.make(transport: transport, maxBatchSize: 2)
        for _ in 0..<5 {
            sut.record(SentryMetric(name: "a", value: .counter(1)))
        }

        // Act
        await sut.flush()

        // Assert
        #expect(transport.batches.map { $0.count } == [2, 2, 1])
    }

    @Test
    func flush_withEmptyBuffer_shouldSendNothing() async {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetrics.make(transport: transport)

        // Act
        await sut.flush()

        // Assert
        #expect(transport.envelopes.isEmpty)
    }

    @Test
    func record_withFullBuffer_shouldDropMetric() async {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetrics.make(transport: transport, maxBatchSize: 2, maxBufferSize: 2)

        // Act
        for _ in 0..<3 {
            sut.record(SentryMetric(name: "a", value: .counter(1)))
        }
        await sut.flush()

        // Assert
        #expect(transport.batches.map { $0.count } == [2])
    }

    @Test
    func flush_afterRateLimit_shouldDropMetrics() async {
        // Arrange
        let transport = MockMetricsTransport(response: .init(status: 429, rateLimits: ["60:trace_metric:project"]))
        let sut = SentryMetrics.make(transport: transport)
        sut.record(SentryMetric(name: "a", value: .counter(1)))
        await sut.flush()

        // Act
        sut.record(SentryMetric(name: "b", value: .counter(1)))
        await sut.flush()

        // Assert
        #expect(transport.envelopes.count == 1)
    }

    @Test
    func processMetrics_whenCancelled_shouldSendRemainingMetrics() async {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetrics.make(transport: transport)
        let task = Task { await sut.processMetrics() }
        sut.record(SentryMetric(name: "a", value: .counter(1)))

        // Act
        task.cancel()
        await task.value

        // Assert
        #expect(transport.batches.map { $0.count } == [1])
    }

    @Test
    func processMetrics_withFullBatch_shouldSendBeforeFlushInterval() async throws {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetrics.make(transport: transport, maxBatchSize: 2)
        let task = Task { await sut.processMetrics() }
        defer { task.cancel() }

        // Act
        sut.record(SentryMetric(name: "a", value: .counter(1)))
        sut.record(SentryMetric(name: "b", value: .counter(1)))

        // Assert
        for _ in 0..<100 where transport.envelopes.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(transport.batches.map { $0.count } == [2])
    }

    @Test
    func finish_shouldSendRemainingMetricsAndReturn() async {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetrics.make(transport: transport)
        let task = Task { await sut.processMetrics() }
        sut.record(SentryMetric(name: "a", value: .counter(1)))

        // Act
        sut.finish()
        await task.value

        // Assert
        #expect(transport.batches.map { $0.count } == [1])
    }
}
