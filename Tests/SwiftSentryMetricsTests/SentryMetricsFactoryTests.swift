import CoreMetrics
import Foundation
@testable import SwiftSentryMetrics
import Testing

@Suite
struct SentryMetricsFactoryTests {
    @Test
    func counter_shouldSendCounterWithDimensionsAndTraceID() async throws {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetricsFactory(
            metrics: .make(transport: transport),
            traceID: { "0123456789abcdef0123456789abcdef" }
        )

        // Act
        sut.makeCounter(label: "bff_unreported_events_total", dimensions: [("event", "Not found")]).increment(by: 3)
        await flush(sut)

        // Assert
        let metric = try #require(transport.batches.first?.first)
        #expect(metric["name"] as? String == "bff_unreported_events_total")
        #expect(metric["type"] as? String == "counter")
        #expect(metric["value"] as? Int == 3)
        #expect(metric["trace_id"] as? String == "0123456789abcdef0123456789abcdef")
        let attributes = try #require(metric["attributes"] as? [String: [String: Any]])
        #expect(attributes["event"]?["value"] as? String == "Not found")
    }

    @Test
    func counter_withExcludedLabel_shouldSendNothing() async {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetricsFactory(metrics: .make(transport: transport), isIncluded: { $0.hasPrefix("bff_") })

        // Act
        sut.makeCounter(label: "http_requests_total", dimensions: []).increment(by: 1)
        await flush(sut)

        // Assert
        #expect(transport.envelopes.isEmpty)
    }

    @Test
    func counter_withEmptyTraceID_shouldUseRandomTraceID() async throws {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetricsFactory(metrics: .make(transport: transport), traceID: { "" })

        // Act
        sut.makeCounter(label: "a", dimensions: []).increment(by: 1)
        await flush(sut)

        // Assert
        let traceID = try #require(transport.batches.first?.first?["trace_id"] as? String)
        #expect(traceID.count == 32)
    }

    @Test
    func recorderTimerAndMeter_shouldSendDistributionsAndGauges() async throws {
        // Arrange
        let transport = MockMetricsTransport()
        let sut = SentryMetricsFactory(metrics: .make(transport: transport))

        // Act
        sut.makeRecorder(label: "size", dimensions: [], aggregate: true).record(Int64(2))
        sut.makeRecorder(label: "queue", dimensions: [], aggregate: false).record(3.5)
        sut.makeTimer(label: "duration", dimensions: []).recordNanoseconds(1000)
        await flush(sut)

        // Assert
        let metrics = try #require(transport.batches.first)
        #expect(metrics.compactMap { $0["type"] as? String } == ["distribution", "gauge", "distribution"])
        #expect(metrics.compactMap { $0["value"] as? Double } == [2, 3.5, 1000])
        #expect(metrics.last?["unit"] as? String == "nanosecond")
    }

    private func flush(_ factory: SentryMetricsFactory) async {
        await factory.metrics.flush()
    }
}
